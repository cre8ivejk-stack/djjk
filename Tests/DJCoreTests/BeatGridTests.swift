import AVFoundation
import Foundation
import Testing
@testable import DJCore

/// 시험용 박자 소리: 박마다 저음 북(쿵), 박 사이에 작은 하이햇(칫). firstBeat 초부터 시작.
func makeBeatSamples(bpm: Double, firstBeat: Double, seconds: Double, sampleRate: Double = 44_100,
                     hats: Bool = true) -> [Float] {
    let count = Int(seconds * sampleRate)
    var s = [Float](repeating: 0, count: count)
    let beatLen = 60 / bpm
    var seed: UInt32 = 12345
    func noise() -> Float {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        return Float(seed >> 8) / Float(1 << 24) * 2 - 1
    }
    var k = 0
    while true {
        let t = firstBeat + Double(k) * beatLen
        if t >= seconds { break }
        let start = Int(t * sampleRate)
        // 북: 60Hz 사인, 0.15초 동안 줄어듦
        for i in 0..<Int(0.15 * sampleRate) where start + i < count {
            let tt = Double(i) / sampleRate
            s[start + i] += Float(0.8 * exp(-tt * 25) * sin(2 * .pi * 60 * tt))
        }
        if hats {
            let h = Int((t + beatLen / 2) * sampleRate)
            for i in 0..<Int(0.03 * sampleRate) where h + i < count {
                let tt = Double(i) / sampleRate
                s[h + i] += Float(0.15 * exp(-tt * 120)) * noise()
            }
        }
        k += 1
    }
    return s
}

/// 박자 소리를 파일로(스테레오 wav)
func makeBeatFile(bpm: Double, firstBeat: Double, seconds: Double) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("djjk-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("박자\(Int(bpm)).wav")
    let sr = 44_100.0
    let mono = makeBeatSamples(bpm: bpm, firstBeat: firstBeat, seconds: seconds, sampleRate: sr)
    let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(mono.count))!
    buf.frameLength = AVAudioFrameCount(mono.count)
    for c in 0..<2 {
        let ch = buf.floatChannelData![c]
        for i in mono.indices { ch[i] = mono[i] }
    }
    try file.write(from: buf)
    return url
}

/// 두 박 위치의 차이(박 단위, -0.5…0.5)
private func phaseError(_ a: Double, _ b: Double, beatLength: Double) -> Double {
    var d = (a - b) / beatLength
    d -= d.rounded()
    return d * beatLength
}

@Test(arguments: [(124.0, 0.30), (128.0, 0.05), (92.0, 0.41), (140.0, 0.2), (174.0, 0.1), (100.5, 0.25)])
func bpmAnalyzerFindsTempoAndFirstBeat(bpm: Double, first: Double) {
    let samples = makeBeatSamples(bpm: bpm, firstBeat: first, seconds: 40)
    let grid = BPMAnalyzer.analyze(samples: samples, sampleRate: 44_100)
    #expect(grid != nil)
    guard let grid else { return }
    #expect(abs(grid.bpm - bpm) < 0.05, "찾은 BPM \(grid.bpm), 실제 \(bpm)")
    let err = phaseError(grid.firstBeat, first, beatLength: grid.beatLength)
    #expect(abs(err) < 0.015, "첫 박 \(grid.firstBeat), 실제 \(first), 차이 \(err)")
}

@Test func bpmAnalyzerReadsFile() throws {
    let url = try makeBeatFile(bpm: 126, firstBeat: 0.12, seconds: 20)
    let grid = try BPMAnalyzer.analyze(url: url)
    #expect(grid.map { abs($0.bpm - 126) < 0.05 } == true)
}

@Test func bpmAnalyzerGivesUpOnSilenceAndShortSound() {
    #expect(BPMAnalyzer.analyze(samples: [Float](repeating: 0, count: 44_100 * 10), sampleRate: 44_100) == nil)
    #expect(BPMAnalyzer.analyze(samples: [Float](repeating: 0.1, count: 2_000), sampleRate: 44_100) == nil)
}

@Test func syncTempoMath() {
    // 124 곡을 128 에 맞추면 +3.23%
    #expect(abs(Mixer.syncTempoPercent(followerBPM: 124, leaderCurrentBPM: 128)! - 3.2258) < 0.001)
    // 87 곡을 174 에 맞추면 반 템포로 보고 0%
    #expect(abs(Mixer.syncTempoPercent(followerBPM: 87, leaderCurrentBPM: 174)!) < 1e-9)
    #expect(Mixer.syncTempoPercent(followerBPM: 0, leaderCurrentBPM: 120) == nil)
}

/// 덱이 분석을 마칠 때까지 기다린다
@MainActor private func waitForGrid(_ deck: Deck) async throws {
    for _ in 0..<300 where deck.isAnalyzingBPM { try await Task.sleep(nanoseconds: 20_000_000) }
}

@Test @MainActor func deckAnalyzesBPMAndTempoChangesSpeed() async throws {
    let mixer = Mixer()
    let deck = mixer.deckA
    deck.volume = 0
    var reported: BeatGrid?
    deck.onBeatGridChanged = { _, g in reported = g }
    deck.load(url: try makeBeatFile(bpm: 120, firstBeat: 0.2, seconds: 12))
    try await waitForGrid(deck)
    #expect(abs((deck.bpm ?? 0) - 120) < 0.05)
    #expect(reported == deck.beatGrid)

    mixer.setTempo(deck, percent: 5)
    #expect(abs((deck.currentBPM ?? 0) - 126) < 0.06)
    mixer.setTempo(deck, percent: 30)                 // 밀대 범위(±8%) 밖은 끝으로
    #expect(deck.tempoPercent == 8)

    // 템포 +50%: 곡은 흐른 시간의 1.5배만큼 간다 (재생기가 실제로 내보낸 양으로 확인)
    deck.tempoRange = 50
    mixer.setTempo(deck, percent: 50)
    deck.play()
    try await Task.sleep(nanoseconds: 600_000_000)
    let t = deck.preciseTime
    let r = deck.rendererPosition() ?? 0
    deck.stop()
    #expect(t > 0.75, "흘러간 곡 시간 \(t)")
    #expect(abs(t - r) < 0.06, "셈한 위치 \(t), 재생기 위치 \(r)")

    deck.halveBPM()
    #expect(abs((deck.bpm ?? 0) - 60) < 0.03)
    deck.doubleBPM()
    #expect(abs((deck.bpm ?? 0) - 120) < 0.05)
}

@Test @MainActor func keyLockKeepsSpeed() async throws {
    let mixer = Mixer()
    let deck = mixer.deckA
    deck.volume = 0
    deck.load(url: try makeBeatFile(bpm: 120, firstBeat: 0.2, seconds: 6), knownBeatGrid: BeatGrid(bpm: 120, firstBeat: 0.2))
    deck.keyLock = true
    deck.tempoRange = 50
    mixer.setTempo(deck, percent: 50)
    let started = Date()
    deck.play()
    try await Task.sleep(nanoseconds: 600_000_000)
    let t = deck.preciseTime
    let elapsed = Date().timeIntervalSince(started)
    deck.stop()
    // 1.5배속: 곡 시간 ≈ (흐른 시간 - 시작 여유 0.06초) × 1.5 (여유 있게 0.3초까지 봐준다)
    #expect(t > (elapsed - 0.3) * 1.5 && t <= (elapsed - 0.05) * 1.5, "흐른 시간 \(elapsed), 곡 시간 \(t)")
}

@Test @MainActor func syncMatchesTempoAndBeats() async throws {
    let mixer = Mixer()
    let a = mixer.deckA, b = mixer.deckB
    a.volume = 0; b.volume = 0
    a.load(url: try makeBeatFile(bpm: 128, firstBeat: 0.10, seconds: 20))
    b.load(url: try makeBeatFile(bpm: 124, firstBeat: 0.33, seconds: 20))
    try await waitForGrid(a)
    try await waitForGrid(b)
    #expect(a.beatGrid != nil && b.beatGrid != nil)

    // 둘 다 재생 중 → B 싱크: B 템포가 128 에 맞고 박이 맞는다
    a.play()
    b.seek(to: 3.71)                                  // 일부러 박을 어긋나게
    b.play()
    try await Task.sleep(nanoseconds: 300_000_000)
    mixer.toggleSync(b)
    #expect(b.isSyncOn && !a.isSyncOn)
    #expect(abs((b.currentBPM ?? 0) - (a.currentBPM ?? 0)) < 0.01)
    #expect(abs((b.currentBPM ?? 0) - 128) < 0.06)
    try await Task.sleep(nanoseconds: 500_000_000)
    let pa = a.beatGrid!.phase(at: a.preciseTime)
    let pb = b.beatGrid!.phase(at: b.preciseTime)
    var d = pa - pb; d -= d.rounded()
    let ms = abs(d) * 60 / 128 * 1000
    #expect(ms < 25, "두 덱 박 차이 \(ms)ms")

    // 기준 덱(A) 템포를 바꾸면 B 가 따라간다
    mixer.setTempo(a, percent: 2)
    #expect(abs((b.currentBPM ?? 0) - (a.currentBPM ?? 0)) < 0.01)
    // B 밀대를 직접 움직이면 싱크가 꺼진다
    mixer.setTempo(b, percent: 0)
    #expect(!b.isSyncOn)
    a.stop(); b.stop()
}

/// 박자 정보가 정확할 때 싱크 뒤(그리고 멈췄다 다시 재생한 뒤) 두 덱의 박 차이가 10ms 안인지. 보통 1ms 안팎.
/// 재생기 숫자로 재므로 같은 템포만 본다(다른 템포는 속도 장치가 소리를 미리 당겨 가서 재생기 숫자가 한 차례씩 튐 →
/// 다른 템포는 ProbeTests 의 실제 소리 시험이 맡는다)
@Test(arguments: [128.0]) @MainActor func syncAlignsBeatsTightly(bBPM: Double) async throws {
    let mixer = Mixer()
    let a = mixer.deckA, b = mixer.deckB
    a.volume = 0; b.volume = 0
    a.load(url: try makeBeatFile(bpm: 128, firstBeat: 0.10, seconds: 20), knownBeatGrid: BeatGrid(bpm: 128, firstBeat: 0.10))
    b.load(url: try makeBeatFile(bpm: bBPM, firstBeat: 0.33, seconds: 20), knownBeatGrid: BeatGrid(bpm: bBPM, firstBeat: 0.33))
    a.play(); b.seek(to: 3.71); b.play()
    try await Task.sleep(nanoseconds: 300_000_000)
    mixer.toggleSync(b)
    // 박 차이는 덱이 셈한 위치가 아니라 재생기가 실제로 내보낸 양으로 잰다(따로 재서 맞춰 보기)
    func beatGapMs() -> Double? {
        guard let ra = a.rendererPosition(), let rb = b.rendererPosition() else { return nil }
        var d = a.beatGrid!.phase(at: ra) - b.beatGrid!.phase(at: rb)
        d -= d.rounded()
        return abs(d) * 60 / 128 * 1000
    }
    // 사람 귀로 두 박이 어긋나게 들리기 시작하는 건 보통 10ms 넘어서부터
    for _ in 0..<3 {
        try await Task.sleep(nanoseconds: 150_000_000)
        let ms = beatGapMs()
        #expect(ms != nil && ms! < 10, "두 덱 박 차이 \(ms ?? -1)ms")
    }
    // 싱크가 켜진 B를 멈췄다가 다시 재생해도 박이 맞는다
    b.pause()
    try await Task.sleep(nanoseconds: 200_000_000)
    mixer.togglePlay(b)
    try await Task.sleep(nanoseconds: 300_000_000)
    let ms = beatGapMs()
    #expect(ms != nil && ms! < 10, "다시 재생 뒤 박 차이 \(ms ?? -1)ms")
    a.stop(); b.stop()
}

@Test @MainActor func libraryRecordsBPM() throws {
    let library = Library()
    let url = URL(fileURLWithPath: "/없는/곡.mp3")
    library.record(BeatGrid(bpm: 125, firstBeat: 0), for: url)
    #expect(library.beatGrids[url]?.bpm == 125)
}

@Test func beatGridMath() {
    let g = BeatGrid(bpm: 120, firstBeat: 1.3)        // 박 간격 0.5초 → 첫 박은 0.3초로 맞춰짐
    #expect(abs(g.firstBeat - 0.3) < 1e-9)
    #expect(abs(g.phase(at: 0.3)) < 1e-9)
    #expect(abs(g.phase(at: 0.55) - 0.5) < 1e-9)
    #expect(g.beats(from: 0, to: 1.4).count == 3)     // 0.3 0.8 1.3
    #expect(g.doubled().bpm == 240 && g.halved().bpm == 60)
}
