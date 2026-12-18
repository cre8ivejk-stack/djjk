import AVFoundation
import Foundation
import Testing
@testable import DJCore

/// 북 소리 사이 간격이 모두 beat 초(±tol)인지. 끊김이 있으면 간격이 길어지고, 엉뚱한 곳으로 뛰면 짧아진다.
private func worstIntervalError(_ times: [Double], beat: Double) -> Double {
    guard times.count >= 2 else { return .infinity }
    var worst = 0.0
    for i in 1..<times.count { worst = max(worst, abs(times[i] - times[i - 1] - beat)) }
    return worst * 1000
}

/// 루프가 끊김 없이 되풀이되고, 풀면 끊김 없이 앞으로 이어지는지 (실제 나가는 소리로, 키락 끔/켬)
@Test(arguments: [false, true]) @MainActor func loopRepeatsAndExitsSeamlessly(keyLock: Bool) async throws {
    let mixer = Mixer()
    let deck = mixer.deckA
    deck.volume = 0
    deck.load(url: try makeBeatFile(bpm: 120, firstBeat: 0, seconds: 12), knownBeatGrid: BeatGrid(bpm: 120, firstBeat: 0))
    deck.keyLock = keyLock
    let listener = OnsetListener()
    listener.attach(to: deck.timePitch)
    defer { deck.timePitch.removeTap(onBus: 0) }

    deck.seek(to: 3.05)
    deck.play()
    try await Task.sleep(nanoseconds: 250_000_000)
    deck.setLoop(beats: 2)                                  // 지금(약 3.25초) 바로 앞 박 3.0초부터 2박 = 3.0~4.0초
    #expect(deck.loop == LoopRegion(start: 3.0, end: 4.0, beats: 2))
    let loopOn = AVAudioTime.seconds(forHostTime: mach_absolute_time())
    try await Task.sleep(nanoseconds: 2_600_000_000)        // 루프를 두 번쯤 돈다
    let inLoop = deck.preciseTime
    #expect(inLoop >= 3.0 && inLoop < 4.0, "루프 안 위치 \(inLoop)")

    deck.exitLoop()
    let off = AVAudioTime.seconds(forHostTime: mach_absolute_time())
    try await Task.sleep(nanoseconds: 1_600_000_000)
    let after = deck.preciseTime
    deck.stop()
    #expect(after > 4.2, "루프를 푼 뒤 앞으로 이어져야 함: \(after)")

    let looped = listener.times.filter { $0 > loopOn - 0.3 && $0 < off }
    let all = listener.times.filter { $0 > loopOn - 0.3 }
    let e1 = worstIntervalError(looped, beat: 0.5), e2 = worstIntervalError(all, beat: 0.5)
    print("루프 북 간격 오차(키락 \(keyLock)): 루프 중 \(e1)ms(\(looped.count)번), 푼 뒤까지 \(e2)ms(\(all.count)번)")
    #expect(looped.count >= 5)
    #expect(e1 < 5, "루프 되감기에서 끊김·어긋남 \(e1)ms")
    #expect(e2 < 5, "루프를 풀 때 끊김·어긋남 \(e2)ms")
}

/// 아주 짧은 루프(이미 재생기에 넣어 둔 소리보다 끝이 앞)도 루프 안에 머무는지
@Test @MainActor func veryShortLoopStaysInside() async throws {
    let mixer = Mixer()
    let deck = mixer.deckA
    deck.volume = 0
    deck.load(url: try makeBeatFile(bpm: 120, firstBeat: 0, seconds: 8), knownBeatGrid: BeatGrid(bpm: 120, firstBeat: 0))
    deck.seek(to: 2.0)
    deck.play()
    try await Task.sleep(nanoseconds: 300_000_000)
    deck.setLoop(beats: 0.125)                              // 1/8 박 = 0.0625초
    guard let loop = deck.loop else { Issue.record("루프가 안 걸림"); return }
    #expect(abs(loop.length - 0.0625) < 1e-6)
    for _ in 0..<5 {
        try await Task.sleep(nanoseconds: 150_000_000)
        let t = deck.preciseTime
        #expect(t >= loop.start - 0.001 && t < loop.end + 0.001, "위치 \(t), 루프 \(loop)")
    }
    deck.stop()
}

/// 재생 중에 루프 길이를 ÷2 하면 소리도 새 길이로 도는지(화면 칸만 바뀌고 소리는 옛 길이로 돌던 문제)
@Test @MainActor func halveLoopWhilePlayingChangesSound() async throws {
    let mixer = Mixer()
    let deck = mixer.deckA
    deck.volume = 0
    deck.load(url: try makeBeatFile(bpm: 120, firstBeat: 0, seconds: 12), knownBeatGrid: BeatGrid(bpm: 120, firstBeat: 0))
    deck.seek(to: 2.05)
    deck.play()
    try await Task.sleep(nanoseconds: 200_000_000)
    deck.setLoop(beats: 4)                                  // 2.0~4.0
    try await Task.sleep(nanoseconds: 300_000_000)          // 약 2.5초 자리
    deck.halveLoop()                                        // 2.0~3.0
    #expect(deck.loop == LoopRegion(start: 2.0, end: 3.0, beats: 2))
    var outside = 0
    for _ in 0..<12 {                                       // 1.8초 동안: 옛 길이(4.0까지)로 돌면 3.0 뒤로 나간다
        try await Task.sleep(nanoseconds: 150_000_000)
        let t = deck.preciseTime
        if !(t >= 1.999 && t < 3.001) { outside += 1 }
    }
    deck.stop()
    #expect(outside == 0, "새 루프(2.0~3.0) 밖으로 나간 횟수 \(outside)")
}

/// 멈춘 상태에서 루프 단추·반·두 배·켜기 끄기와, 루프 밖으로 옮기면 풀리는지
@Test @MainActor func loopButtonsWhilePaused() throws {
    let deck = Deck(name: "A")
    deck.load(url: try makeBeatFile(bpm: 120, firstBeat: 0.1, seconds: 10), knownBeatGrid: BeatGrid(bpm: 120, firstBeat: 0.1))
    deck.seek(to: 2.37)
    deck.beatLoop(4)                                        // 바로 앞 박 2.1초부터 4박(2초)
    #expect(deck.loop == LoopRegion(start: 2.1, end: 4.1, beats: 4))
    deck.halveLoop()
    #expect(deck.loop?.end == 3.1 && deck.loopBeats == 2)
    deck.doubleLoop(); deck.doubleLoop()
    #expect(abs((deck.loop?.end ?? 0) - 6.1) < 1e-9 && deck.loopBeats == 8)
    deck.beatLoop(8)                                        // 같은 길이를 다시 누르면 풀림
    #expect(!deck.isLoopOn && deck.loopBeats == 8)
    deck.toggleLoop()
    #expect(deck.loop?.beats == 8)
    deck.toggleLoop()
    #expect(!deck.isLoopOn)

    // 루프 끝 뒤에 멈춰 있을 때 길이를 줄이면 루프 안으로 접힌다
    deck.seek(to: 2.9)
    deck.beatLoop(2)                                        // 2.6~3.6
    deck.halveLoop()                                        // 2.6~3.1, 2.9 는 안
    #expect(abs(deck.currentTime - 2.9) < 0.001)
    deck.halveLoop()                                        // 2.6~2.85, 2.9 → 2.65
    #expect(abs(deck.currentTime - 2.65) < 0.001)
    deck.seek(to: 7)                                        // 루프 밖으로 가면 풀림
    #expect(!deck.isLoopOn)
    // 퀀타이즈를 끄면 지금 자리에서 바로 시작
    deck.quantize = false
    deck.beatLoop(1)
    #expect(deck.loop.map { abs($0.start - 7) < 1e-9 } == true)
}

/// 핫큐: 비어 있으면 저장(가장 가까운 박), 있으면 그곳으로, 지우기
@Test @MainActor func hotCuesSetJumpAndClear() async throws {
    let mixer = Mixer()
    let deck = mixer.deckA
    deck.volume = 0
    deck.load(url: try makeBeatFile(bpm: 120, firstBeat: 0, seconds: 10), knownBeatGrid: BeatGrid(bpm: 120, firstBeat: 0))
    deck.seek(to: 1.23)
    mixer.hotCue(deck, 0)
    #expect(deck.hotCues[0] == 1.0)                         // 가장 가까운 박
    deck.quantize = false
    deck.seek(to: 5.37)
    mixer.hotCue(deck, 2)
    #expect(abs((deck.hotCues[2] ?? 0) - 5.37) < 1e-6)     // 퀀타이즈 끄면 그 자리 그대로
    deck.quantize = true

    // 멈춰 있을 때 저장된 핫큐를 누르면 그곳부터 재생
    mixer.hotCue(deck, 0)
    #expect(deck.isPlaying)
    try await Task.sleep(nanoseconds: 300_000_000)
    #expect(deck.preciseTime > 1.1 && deck.preciseTime < 1.4, "\(deck.preciseTime)")
    // 재생 중 핫큐 3으로 뛰면, 퀀타이즈라 박 안 위치(위상)는 지킨다
    mixer.hotCue(deck, 2)
    try await Task.sleep(nanoseconds: 200_000_000)
    let t = deck.preciseTime
    #expect(t > 5.0 && t < 5.9, "\(t)")
    deck.pause()
    deck.clearHotCue(0)
    #expect(deck.hotCues[0] == nil && deck.hotCues[2] != nil)
    deck.stop()
}

/// 큐 단추: 멈춰 있으면 그 자리를 큐로(가장 가까운 박), 재생 중이면 큐로 돌아가 멈춤
@Test @MainActor func cueButton() async throws {
    let deck = Deck(name: "A")
    deck.volume = 0
    deck.load(url: try makeBeatFile(bpm: 120, firstBeat: 0, seconds: 10), knownBeatGrid: BeatGrid(bpm: 120, firstBeat: 0))
    #expect(deck.cuePoint == 0)
    deck.seek(to: 2.1)
    deck.cue()
    #expect(deck.cuePoint == 2.0 && deck.currentTime == 2.0)
    deck.play()
    try await Task.sleep(nanoseconds: 300_000_000)
    deck.cue()
    #expect(!deck.isPlaying)
    #expect(deck.currentTime == 2.0)
    // 곡을 새로 올리면 큐·핫큐·루프는 비워진다
    deck.setHotCue(1)
    deck.beatLoop(4)
    deck.load(url: try makeBeatFile(bpm: 120, firstBeat: 0, seconds: 5), knownBeatGrid: BeatGrid(bpm: 120, firstBeat: 0))
    #expect(deck.cuePoint == 0 && deck.hotCues.allSatisfy { $0 == nil } && !deck.isLoopOn)
}

/// 싱크 맞춘 덱이 재생 중 핫큐로 뛰어도 두 덱의 박이 그대로 맞는지 (실제 나가는 소리로)
@Test @MainActor func hotCueJumpKeepsSync() async throws {
    let mixer = Mixer()
    let a = mixer.deckA, b = mixer.deckB
    a.volume = 0; b.volume = 0
    a.load(url: try makeBeatFile(bpm: 128, firstBeat: 0.10, seconds: 20), knownBeatGrid: BeatGrid(bpm: 128, firstBeat: 0.10))
    b.load(url: try makeBeatFile(bpm: 124, firstBeat: 0.33, seconds: 20), knownBeatGrid: BeatGrid(bpm: 124, firstBeat: 0.33))
    let la = OnsetListener(), lb = OnsetListener()
    la.attach(to: a.timePitch); lb.attach(to: b.timePitch)
    defer { a.timePitch.removeTap(onBus: 0); b.timePitch.removeTap(onBus: 0) }
    b.seek(to: 2.0)
    mixer.hotCue(b, 0)                                      // 2.0초 근처 박에 핫큐 1
    b.seek(to: 6.0)
    a.play(); b.play()
    try await Task.sleep(nanoseconds: 300_000_000)
    mixer.toggleSync(b)
    try await Task.sleep(nanoseconds: 800_000_000)
    mixer.hotCue(b, 0)                                      // 재생 중 핫큐로 뜀
    let jumpedAt = AVAudioTime.seconds(forHostTime: mach_absolute_time()) + 0.2
    try await Task.sleep(nanoseconds: 1_500_000_000)
    let pos = b.preciseTime
    a.stop(); b.stop()
    #expect(pos > 2.0 && pos < 4.5, "핫큐로 뛰었어야 함: \(pos)")
    let ta = la.times.filter { $0 > jumpedAt }, tb = lb.times.filter { $0 > jumpedAt }
    #expect(ta.count >= 2 && tb.count >= 2)
    var worst = 0.0
    for t in tb {
        guard let nearest = ta.min(by: { abs($0 - t) < abs($1 - t) }) else { continue }
        worst = max(worst, abs(nearest - t) * 1000)
    }
    print("핫큐로 뛴 뒤 두 덱 박 차이: \(worst)ms")
    #expect(worst < 10, "핫큐로 뛴 뒤 박 차이 \(worst)ms")
}
