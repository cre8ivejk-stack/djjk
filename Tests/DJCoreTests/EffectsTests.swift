import AVFoundation
import Foundation
import Testing
@testable import DJCore

/// 박자 소리를 크기(gain)를 바꿔 파일로
private func makeScaledBeatFile(bpm: Double, seconds: Double, gain: Float) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("djjk-fx-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("크기\(gain).wav")
    let sr = 44_100.0
    let mono = makeBeatSamples(bpm: bpm, firstBeat: 0.1, seconds: seconds, sampleRate: sr)
    let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(mono.count))!
    buf.frameLength = AVAudioFrameCount(mono.count)
    for c in 0..<2 {
        let ch = buf.floatChannelData![c]
        for i in mono.indices { ch[i] = mono[i] * gain }
    }
    try file.write(from: buf)
    return url
}

/// 장치에서 나가는 소리를 엿들어 가장 큰 값을 모은다(reset 으로 새로 셈)
private final class PeakProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var top: Float = 0
    init(_ node: AVAudioNode) {
        node.installTap(onBus: 0, bufferSize: 1024, format: nil) { [self] buf, _ in
            let p = LevelMeter.peak(of: buf)
            lock.lock(); top = max(top, p); lock.unlock()
        }
    }
    func reset() { lock.lock(); top = 0; lock.unlock() }
    var peak: Float { lock.lock(); defer { lock.unlock() }; return top }
}

@MainActor
@Suite struct EffectsTests {

    private func wait(_ what: () -> Bool, seconds: Double) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !what() && Date() < end { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func 필터_손잡이_주파수() {
        #expect(Deck.filterFrequencies(0).lowPass == nil && Deck.filterFrequencies(0).highPass == nil)
        let left = Deck.filterFrequencies(-1)
        #expect(abs((left.lowPass ?? 0) - 180) < 1 && left.highPass == nil)
        let right = Deck.filterFrequencies(1)
        #expect(abs((right.highPass ?? 0) - 7_000) < 1 && right.lowPass == nil)
        // 반쯤 돌리면 그 사이(로그 간격)
        let half = Deck.filterFrequencies(-0.5).lowPass ?? 0
        #expect(half > 1_500 && half < 2_500)
        let deck = Deck(name: "시험")
        deck.filter = -0.6
        #expect(deck.filter == -0.6)
        deck.filter = 0
    }

    @Test func 자동_크기_계산() {
        #expect(Deck.autoGain(forLoudness: -12) == 0)
        #expect(Deck.autoGain(forLoudness: -6) == -6)        // 큰 곡은 줄이고
        #expect(Deck.autoGain(forLoudness: -16) == 4)        // 작은 곡은 키움
        #expect(Deck.autoGain(forLoudness: -40) == Deck.autoGainRange.upperBound)   // 너무 많이 키우지는 않음
        #expect(Deck.autoGain(forLoudness: 5) == Deck.autoGainRange.lowerBound)
        #expect(Deck.autoGain(forLoudness: .nan) == 0)
    }

    @Test func 소리_크기를_재고_저장하고_맞춤() async throws {
        // 같은 소리를 절반 크기로 만들면 약 6 dB 작게 재야 함
        let loud = try makeScaledBeatFile(bpm: 120, seconds: 6, gain: 1)
        let quiet = try makeScaledBeatFile(bpm: 120, seconds: 6, gain: 0.5)
        let l1 = try #require(try Waveform.analyze(url: loud).loudness)
        let l2 = try #require(try Waveform.analyze(url: quiet).loudness)
        print("소리 크기(LUFS):", l1, l2)
        #expect(abs((l1 - l2) - 6.02) < 0.3, "크기 차이 \(l1 - l2) dB")
        // 아주 조용한(무음) 곡은 모름
        let silent = Waveform.gatedLoudness([Double](repeating: 0, count: 50))
        #expect(silent == nil)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("djjk-fx-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let memory = TrackMemory(fileURL: dir.appendingPathComponent("tracks.json"))
        let mixer = Mixer(memory: memory)
        let deck = mixer.deckA
        deck.load(url: quiet)
        try await wait({ deck.loudness != nil }, seconds: 10)
        #expect(abs((deck.loudness ?? 0) - l2) < 0.01)
        #expect(abs(deck.autoGainDB - Deck.autoGain(forLoudness: l2)) < 0.01)
        #expect(abs((memory.saved(for: quiet)?.loudness ?? 0) - l2) < 0.01, "소리 크기를 곡 정보에 저장")
        // 다시 올리면 분석을 기다리지 않고 바로 맞춤
        mixer.deckB.load(url: quiet)
        #expect(mixer.deckB.loudness != nil)
        mixer.autoGainOn = false
        #expect(deck.autoGainDB == 0 && mixer.deckB.autoGainDB == 0)
        mixer.autoGainOn = true
        #expect(deck.autoGainDB != 0)
    }

    @Test func 에코와_필터가_실제_소리에_걸림() async throws {
        let mixer = Mixer()
        let deck = mixer.deckA
        let url = try makeBeatFile(bpm: 120, firstBeat: 0.05, seconds: 8)
        deck.load(url: url, knownBeatGrid: BeatGrid(bpm: 120, firstBeat: 0.05))
        let echoMeter = PeakProbe(deck.echo), eqMeter = PeakProbe(deck.eqNode)
        defer { deck.echo.removeTap(onBus: 0); deck.eqNode.removeTap(onBus: 0) }
        /// ms 동안 새로 들어온 소리 중 가장 큰 값
        func loudest(_ m: PeakProbe, for ms: Int) async throws -> Float {
            m.reset()
            try await Task.sleep(for: .milliseconds(ms))
            return m.peak
        }
        deck.volume = 0.0001      // 스피커로는 거의 안 들리게(엿듣기만)
        deck.play()
        let plain = try await loudest(eqMeter, for: 1200)
        // 필터를 오른쪽 끝(가늘게)으로: 60Hz 북이 걷혀 훨씬 작아져야 함
        deck.filter = 1
        try await Task.sleep(for: .milliseconds(200))
        let thin = try await loudest(eqMeter, for: 1200)
        deck.filter = 0
        #expect(plain > 0 && thin < plain * 0.4, "필터 전 \(plain) · 후 \(thin)")
        // 에코: 켜기 전에는 메아리 없음, 켜면 메아리, 원래 소리를 끊어도 메아리는 잠깐 남음
        let before = try await loudest(echoMeter, for: 300)
        deck.isEchoOn = true
        let during = try await loudest(echoMeter, for: 1000)
        deck.isEchoOn = false
        mixer.crossfader = 1                 // 덱 A 원래 소리 끊기
        try await Task.sleep(for: .milliseconds(150))
        let cutDry = try await loudest(eqMeter, for: 400)
        let tail = try await loudest(echoMeter, for: 400)
        print("에코 크기 켜기 전·켠 동안·끊은 뒤:", before, during, tail, "끊은 뒤 원래 소리:", cutDry)
        #expect(before < 1e-9)
        #expect(during > 0)
        #expect(cutDry == 0, "원래 소리는 끊김")
        #expect(tail > during * 0.02, "끊어도 남은 메아리가 이어져야 함")
        deck.stop()
    }

    @Test func 리미터는_기본으로_켜짐() {
        let mixer = Mixer()
        #expect(mixer.limiterOn && AudioEngine.shared.isLimiterOn)
        mixer.limiterOn = false
        #expect(!AudioEngine.shared.isLimiterOn)
        mixer.limiterOn = true
        #expect(AudioEngine.shared.isLimiterOn)
    }

    @Test func 큰_BPM_차이_계획() async throws {
        let mixer = Mixer()
        let a = mixer.deckA, b = mixer.deckB
        let one = try makeBeatFile(bpm: 128, firstBeat: 0.10, seconds: 12)
        let mid = try makeBeatFile(bpm: 100, firstBeat: 0.20, seconds: 12)
        a.load(url: one, knownBeatGrid: BeatGrid(bpm: 128, firstBeat: 0.1))
        b.load(url: mid, knownBeatGrid: BeatGrid(bpm: 100, firstBeat: 0.2))
        // 128 → 100 은 약 22% 차이: 두 곡이 반씩 나눠 박을 맞춤
        let split = AutoMix.plan(from: a, to: b, beats: 16)
        #expect(split.kind == .beatMatch && split.split)
        let half = try #require(split.bridgeTargetPercent)
        #expect(abs(half - (sqrt(100.0 / 128) - 1) * 100) < 0.01, "나가는 곡은 절반만: \(half)%")
        #expect(half < -10 && half > -13)
        // 넓게 맞추기를 끄면 효과(기본 에코 아웃)로
        let narrow = AutoMix.plan(from: a, to: b, beats: 16, splitLimit: AutoMix.maxSyncPercent)
        #expect(narrow.kind == .echo)
        // 128 → 92 는 30% 넘음: 고른 효과로
        let far = try makeBeatFile(bpm: 92, firstBeat: 0.20, seconds: 12)
        b.load(url: far, knownBeatGrid: BeatGrid(bpm: 92, firstBeat: 0.2))
        #expect(AutoMix.plan(from: a, to: b, beats: 16).kind == .echo)
        #expect(AutoMix.plan(from: a, to: b, beats: 16, bigGap: .brake).kind == .brake)
        let f = AutoMix.plan(from: a, to: b, beats: 16, bigGap: .filter)
        #expect(f.kind == .filter)
        #expect(abs((f.mixStart - (f.leadStart ?? 0)) - AutoMix.filterLeadBeats * 60 / 128) < 0.01)
        // 가까운 곡(124)은 예전처럼 나가는 곡이 다 옮김
        let near = try makeBeatFile(bpm: 124, firstBeat: 0.20, seconds: 12)
        b.load(url: near, knownBeatGrid: BeatGrid(bpm: 124, firstBeat: 0.2))
        let n = AutoMix.plan(from: a, to: b, beats: 16)
        #expect(n.kind == .beatMatch && !n.split)
        #expect(abs((n.bridgeTargetPercent ?? 0) - (124.0 / 128 - 1) * 100) < 0.01)
        // 계산 도우미
        #expect(AutoMix.brakeSpeed(progress: 0) == 1 && AutoMix.brakeSpeed(progress: 1) == Deck.minSpeedFactor)
        #expect(AutoMix.filterSweep(progress: 0, from: 0) == 0 && AutoMix.filterSweep(progress: 1, from: 0) == AutoMix.filterSweepTo)
    }

    /// 자동 믹스로 128 → 92 BPM 곡을 넘기며 지켜본다
    private func runBigGap(_ style: AutoMix.BigGapStyle,
                           watch: (AutoMix, Deck, Deck) -> Void) async throws -> (AutoMix, Deck, Deck) {
        let mixer = Mixer()
        let a = mixer.deckA, b = mixer.deckB
        a.volume = 0; b.volume = 0
        let one = try makeBeatFile(bpm: 128, firstBeat: 0.10, seconds: 12)
        let two = try makeBeatFile(bpm: 92, firstBeat: 0.20, seconds: 12)
        let auto = AutoMix(mixer: mixer)
        auto.bigGapStyle = style
        auto.add([.init(url: one, title: "하나", artist: ""), .init(url: two, title: "둘", artist: "")])
        auto.start()
        try await wait({ a.beatGrid != nil && b.beatGrid != nil && a.waveform != nil }, seconds: 10)
        a.seek(to: 6.5)
        let end = Date().addingTimeInterval(12)
        while Date() < end, auto.currentDeck !== b {
            watch(auto, a, b)
            try await Task.sleep(for: .milliseconds(15))
        }
        return (auto, a, b)
    }

    @Test func 에코_아웃으로_넘김() async throws {
        var sawEcho = false, sawBassLater = false, sawEchoStatus = false
        var echoBeats: Double?
        let (auto, a, b) = try await runBigGap(.echo) { auto, a, b in
            if case .mixing = auto.phase {
                if a.echoSendLevel > 0 { sawEcho = true; echoBeats = a.echoBeats }
                if auto.status.contains("에코") { sawEchoStatus = true }
                if b.eqLow <= Deck.eqRange.lowerBound { sawBassLater = true }
            }
        }
        #expect(sawEcho, "나가는 곡 마지막 박을 메아리로 보내야 함")
        #expect(echoBeats == AutoMix.echoOutBeats)
        #expect(sawEchoStatus)
        #expect(sawBassLater, "들어오는 곡 저음은 한 마디 늦게")
        #expect(auto.currentDeck === b && b.isPlaying && !a.isPlaying)
        #expect(a.echoSendLevel == 0 && a.echoBeats == 0.75, "에코 설정은 되돌림")
        #expect(b.eqLow == 0 && a.eqLow == 0)
        #expect(b.tempoPercent == 0 && a.tempoPercent == 0, "빠르기는 건드리지 않음")
        auto.stop()
        a.stop(); b.stop()
    }

    @Test func 브레이크로_넘김() async throws {
        var slowest = 1.0, bStartedWhileBraking = false
        let (auto, a, b) = try await runBigGap(.brake) { auto, a, b in
            if case .mixing = auto.phase {
                slowest = min(slowest, a.speedFactor)
                if a.speedFactor > 0.5 && a.isPlaying && b.isPlaying { bStartedWhileBraking = true }
            }
        }
        #expect(slowest < 0.4, "나가는 곡이 느려져야 함: \(slowest)")
        #expect(!bStartedWhileBraking, "다음 곡은 나가는 곡이 멈춘 뒤에")
        #expect(auto.currentDeck === b && b.isPlaying && !a.isPlaying)
        #expect(a.speedFactor == 1)
        auto.stop()
        a.stop(); b.stop()
    }

    @Test func 필터로_넘김() async throws {
        var sweptBeforeMix: Float = 0
        let (auto, a, b) = try await runBigGap(.filter) { auto, a, _ in
            if auto.phase == .playing { sweptBeforeMix = max(sweptBeforeMix, a.filter) }
        }
        #expect(sweptBeforeMix > 0.2, "넘기기 전에 나가는 곡을 가늘게: \(sweptBeforeMix)")
        #expect(auto.currentDeck === b && b.isPlaying && !a.isPlaying)
        #expect(a.filter == 0, "필터는 제자리로")
        auto.stop()
        a.stop(); b.stop()
    }

    @Test func 반씩_나눠_박_맞춰_넘기고_제_빠르기로_돌아감() async throws {
        let mixer = Mixer()
        let a = mixer.deckA, b = mixer.deckB
        a.volume = 0; b.volume = 0
        let one = try makeBeatFile(bpm: 128, firstBeat: 0.10, seconds: 12)
        let two = try makeBeatFile(bpm: 104, firstBeat: 0.20, seconds: 24)
        let auto = AutoMix(mixer: mixer)
        auto.transitionBeats = 8
        auto.add([.init(url: one, title: "하나", artist: ""), .init(url: two, title: "둘", artist: "")])
        auto.start()
        try await wait({ a.beatGrid != nil && b.beatGrid != nil && a.waveform != nil }, seconds: 10)
        let aBPM = try #require(a.bpm), bBPM = try #require(b.bpm)
        let half = try #require(AutoMix.splitTargetPercent(fromBPM: aBPM, toBPM: bBPM))
        a.seek(to: 5)
        var sawMatched = false, aAtMix: Double?, bAtMix: Double?
        let end = Date().addingTimeInterval(12)
        while Date() < end, auto.currentDeck !== b {
            if case .mixing(let p) = auto.phase, p > 0.2 {
                if auto.isBeatMatched { sawMatched = true }
                if aAtMix == nil { aAtMix = a.tempoPercent; bAtMix = b.tempoPercent }
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(sawMatched, "16~30% 차이도 박을 맞춰 넘겨야 함")
        #expect(abs((aAtMix ?? 0) - half) < 0.3, "나가는 곡은 절반만: \(aAtMix ?? -99)% (목표 \(half)%)")
        // 들어온 곡은 나머지 절반(반대쪽)
        #expect((bAtMix ?? 0) > 5, "들어온 곡은 반대쪽으로 절반: \(bAtMix ?? -99)%")
        #expect(auto.currentDeck === b && a.tempoPercent == 0)
        // 넘긴 뒤 들어온 곡이 제 빠르기 쪽으로 돌아가기 시작
        let startReturn = b.tempoPercent
        try await Task.sleep(for: .milliseconds(1500))
        #expect(b.tempoPercent < startReturn - 0.2, "제 빠르기로 되돌리는 중: \(startReturn) → \(b.tempoPercent)")
        #expect(auto.status.contains("되돌리는") || b.tempoPercent < startReturn)
        auto.stop()
        a.stop(); b.stop()
    }
}
