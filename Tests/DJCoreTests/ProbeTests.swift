import AVFoundation
import Foundation
import Testing
@testable import DJCore

/// 덱에서 실제로 나가는 소리(속도·키락 뒤)를 엿들어 북 소리가 시작되는 컴퓨터 시각(초)을 모은다.
final class OnsetListener: @unchecked Sendable {
    private let lock = NSLock()
    private var onsets: [Double] = []
    private var quietSamples = 0
    var times: [Double] { lock.lock(); defer { lock.unlock() }; return onsets }

    func attach(to node: AVAudioNode) {
        node.installTap(onBus: 0, bufferSize: 512, format: nil) { [self] buf, when in
            guard let data = buf.floatChannelData, when.isHostTimeValid else { return }
            let sr = buf.format.sampleRate
            let base = AVAudioTime.seconds(forHostTime: when.hostTime)
            var found: [Double] = []
            for i in 0..<Int(buf.frameLength) {
                if abs(data[0][i]) > 0.3 {
                    if quietSamples > Int(sr * 0.1) { found.append(base + Double(i) / sr) }
                    quietSamples = 0
                } else {
                    quietSamples += 1
                }
            }
            lock.lock(); onsets += found; lock.unlock()
        }
    }
}

/// 싱크 뒤 실제로 나가는 소리에서 두 덱의 북 소리가 같은 때 나는지 (다른 템포 124 → 128, 키락 끔/켬)
@Test(arguments: [false, true]) @MainActor func syncedDecksSoundTogether(keyLock: Bool) async throws {
    let mixer = Mixer()
    let a = mixer.deckA, b = mixer.deckB
    a.volume = 0; b.volume = 0
    a.load(url: try makeBeatFile(bpm: 128, firstBeat: 0.10, seconds: 20), knownBeatGrid: BeatGrid(bpm: 128, firstBeat: 0.10))
    b.load(url: try makeBeatFile(bpm: 124, firstBeat: 0.33, seconds: 20), knownBeatGrid: BeatGrid(bpm: 124, firstBeat: 0.33))
    let la = OnsetListener(), lb = OnsetListener()
    la.attach(to: a.timePitch); lb.attach(to: b.timePitch)
    defer { a.timePitch.removeTap(onBus: 0); b.timePitch.removeTap(onBus: 0) }
    b.keyLock = keyLock
    a.play(); b.seek(to: 3.71); b.play()
    try await Task.sleep(nanoseconds: 300_000_000)
    mixer.toggleSync(b)
    let syncedAt = AVAudioTime.seconds(forHostTime: mach_absolute_time()) + 0.2
    try await Task.sleep(nanoseconds: 1_500_000_000)
    a.stop(); b.stop()
    let ta = la.times.filter { $0 > syncedAt }, tb = lb.times.filter { $0 > syncedAt }
    #expect(ta.count >= 2 && tb.count >= 2)
    var worst = 0.0
    for t in tb {
        guard let nearest = ta.min(by: { abs($0 - t) < abs($1 - t) }) else { continue }
        worst = max(worst, abs(nearest - t) * 1000)
    }
    print("실제 소리 박 차이(가장 큰 값, 키락 \(keyLock)): \(worst)ms, 북 소리 A \(ta.count)번 B \(tb.count)번")
    #expect(worst < 10, "실제 소리 박 차이 \(worst)ms")
}

/// 덱이 셈한 재생 위치(시작 시각·위치·배속 기준)가 재생기가 실제로 내보낸 양과 맞는지 (키락 끔, 여러 배속)
@Test(arguments: [0.0, 8.0, -8.0, 50.0]) @MainActor func countedPositionMatchesRenderer(percent: Double) async throws {
    let mixer = Mixer()
    let deck = mixer.deckA
    deck.volume = 0
    deck.load(url: try makeBeatFile(bpm: 120, firstBeat: 0.2, seconds: 8), knownBeatGrid: BeatGrid(bpm: 120, firstBeat: 0.2))
    deck.tempoRange = 50
    mixer.setTempo(deck, percent: percent)
    deck.play()
    try await Task.sleep(nanoseconds: 300_000_000)
    mixer.setTempo(deck, percent: percent / 2)        // 재생 중에 템포를 바꿔도 맞아야 함
    for _ in 0..<3 {
        try await Task.sleep(nanoseconds: 150_000_000)
        let counted = deck.preciseTime
        guard let rendered = deck.rendererPosition() else { Issue.record("재생기 위치 없음"); return }
        // 재생기 숫자는 소리 장치 한 차례(수십 ms)만큼 늦게 갱신되므로 그만큼은 봐준다
        #expect(abs(counted - rendered) < 0.06, "셈한 위치 \(counted), 재생기 위치 \(rendered)")
    }
    deck.stop()
}
