import Foundation
import Testing
@testable import DJCore

@MainActor
@Suite struct AutoMixTests {

    @Test func 곡_끝_무음은_건너뜀() {
        // 10초 곡, 8초부터 무음
        var peaks = [Float](repeating: 0.5, count: 800)
        peaks += [Float](repeating: 0.001, count: 200)
        let w = Waveform(peaks: peaks, peaksPerSecond: 100)
        #expect(abs(AutoMix.soundEnd(waveform: w, duration: 10) - 8) < 0.02)
        #expect(AutoMix.soundEnd(waveform: nil, duration: 10) == 10)
        // 앞 1초 무음
        let w2 = Waveform(peaks: [Float](repeating: 0, count: 100) + [Float](repeating: 0.4, count: 100), peaksPerSecond: 100)
        #expect(abs(AutoMix.soundStart(waveform: w2) - 1) < 0.02)
    }

    @Test func 마디_머리로_당기고_크로스페이더는_곧게() {
        let g = BeatGrid(bpm: 120, firstBeat: 0.25)      // 박 0.5초, 마디 2초
        #expect(abs(AutoMix.downbeat(atOrBefore: 9.9, grid: g) - 8.25) < 1e-9)
        #expect(abs(AutoMix.downbeat(atOrBefore: 8.25, grid: g) - 8.25) < 1e-9)
        #expect(AutoMix.crossfader(progress: 0, from: -1, toSide: 1) == -1)
        #expect(AutoMix.crossfader(progress: 0.5, from: -1, toSide: 1) == 0)
        #expect(AutoMix.crossfader(progress: 1.2, from: -1, toSide: 1) == 1)
    }

    private func wait(_ what: () -> Bool, seconds: Double) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !what() && Date() < end { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func 박을_맞춰_다음_곡으로_넘김() async throws {
        let mixer = Mixer()
        let a = mixer.deckA, b = mixer.deckB
        a.volume = 0; b.volume = 0
        let one = try makeBeatFile(bpm: 128, firstBeat: 0.10, seconds: 12)
        let two = try makeBeatFile(bpm: 124, firstBeat: 0.33, seconds: 12)
        let auto = AutoMix(mixer: mixer)
        auto.transitionBeats = 8
        auto.add([.init(url: one, title: "하나", artist: ""), .init(url: two, title: "둘", artist: "")])
        auto.start()
        #expect(a.isPlaying && auto.currentDeck === a && mixer.crossfader == -1)
        #expect(b.fileURL?.lastPathComponent == two.lastPathComponent)   // 다음 곡을 미리 올림
        try await wait({ a.beatGrid != nil && b.beatGrid != nil && a.waveform != nil }, seconds: 10)
        a.seek(to: 6)                                    // 시험을 빨리 끝내려고 뒤로 감기

        var sawMatched = false, sawBassKilled = false, sawBridge = false
        var beatGapMs: Double?
        let end = Date().addingTimeInterval(12)
        while Date() < end, auto.currentDeck !== b {
            if auto.phase == .playing, a.tempoPercent < -0.5 { sawBridge = true }   // 템포 다리: 128 → 124 쪽으로
            if case .mixing(let p) = auto.phase {
                if auto.isBeatMatched { sawMatched = true }
                if b.eqLow <= Deck.eqRange.lowerBound { sawBassKilled = true }
                // 넘기는 도중 두 곡의 박 차이
                if p > 0.3, beatGapMs == nil, let ga = a.beatGrid, let gb = b.beatGrid {
                    var d = ga.phase(at: a.preciseTime) - gb.phase(at: b.preciseTime)
                    d -= d.rounded()
                    beatGapMs = abs(d) * 60 / 128 * 1000
                }
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(sawMatched, "박을 맞춰 넘겨야 함")
        #expect(sawBridge, "넘기기 전에 나가는 곡 템포를 다음 곡 쪽으로 옮겨야 함")
        print("자동 믹스 박 차이(ms):", beatGapMs ?? -1)
        #expect((beatGapMs ?? 999) < 25, "넘기는 동안 박 차이 \(beatGapMs ?? -1)ms")
        #expect(sawBassKilled, "들어오는 곡 저음을 처음엔 꺼야 함")
        #expect(auto.currentDeck === b)
        #expect(b.isPlaying && !a.isPlaying)
        #expect(mixer.crossfader == 1)
        #expect(a.eqLow == 0 && b.eqLow == 0)            // 저음은 제자리로
        #expect(!a.isSyncOn && !b.isSyncOn)
        // 들어온 곡은 제 빠르기(원래 BPM) 그대로, 나간 덱은 0% 로
        #expect(abs(b.tempoPercent) < 0.2, "들어온 곡 템포 \(b.tempoPercent)%")
        #expect(abs((b.currentBPM ?? 0) - (b.bpm ?? -1)) < 0.3)
        #expect(a.tempoPercent == 0)
        #expect(auto.queue.isEmpty && auto.phase == .playing)
        auto.stop()
        a.stop(); b.stop()
    }

    @Test func 템포_다리_계산() {
        #expect(AutoMix.bridgeTempo(progress: 0, from: 0, to: -4) == 0)
        #expect(AutoMix.bridgeTempo(progress: 0.5, from: 0, to: -4) == -2)
        #expect(AutoMix.bridgeTempo(progress: 1.5, from: 0, to: -4) == -4)
        #expect(AutoMix.cutCrossfader(progress: 0, toSide: 1) == 0)     // 바로 들어오는 곡 제 소리
        #expect(AutoMix.cutCrossfader(progress: 1, toSide: -1) == -1)
    }

    @Test func BPM_차이가_크면_마디_끝에서_짧게_바꿔_넣고_손대면_멈춤() async throws {
        let mixer = Mixer()
        let a = mixer.deckA, b = mixer.deckB
        a.volume = 0; b.volume = 0
        let one = try makeBeatFile(bpm: 128, firstBeat: 0.10, seconds: 12)
        let two = try makeBeatFile(bpm: 92, firstBeat: 0.20, seconds: 12)
        let auto = AutoMix(mixer: mixer)
        auto.bigGapStyle = .cut          // 예전 방식(마디 끝 바꿔 넣기)을 고른 경우
        auto.add([.init(url: one, title: "하나", artist: ""), .init(url: two, title: "둘", artist: "")])
        auto.start()
        try await wait({ a.beatGrid != nil && b.beatGrid != nil && a.waveform != nil }, seconds: 10)
        let plan = AutoMix.plan(from: a, to: b, beats: 16, bigGap: .cut)
        #expect(!plan.synced && plan.kind == .cut)
        #expect(plan.length < 1.0, "나가는 곡은 2박(약 0.94초) 안에 빠짐: \(plan.length)")
        if let g = a.beatGrid {
            var ph = g.phase(at: plan.mixStart); ph -= ph.rounded()
            #expect(abs(ph) < 0.01, "바꿔 넣는 곳은 박 위")
        }
        a.seek(to: 5)
        try await wait({ if case .mixing(let p) = auto.phase { return p > 0.1 }; return false }, seconds: 8)
        #expect(!auto.isBeatMatched)
        #expect(b.isPlaying && b.tempoPercent == 0 && a.tempoPercent == 0)   // 템포는 건드리지 않음
        #expect(a.eqLow == Deck.eqRange.lowerBound, "나가는 곡 저음을 뺌")
        #expect(b.eqLow == 0, "들어오는 곡 저음은 그대로")
        // 손으로 크로스페이더를 옮기면 멈추고 저음은 되돌림
        mixer.crossfader = -0.9
        auto.tick()
        #expect(!auto.isOn)
        #expect(a.eqLow == 0 && b.eqLow == 0)
        a.stop(); b.stop()
    }

    @Test func BPM_가까운_순서로_정렬() {
        // 반·두 배 템포는 가깝게 본다(64 ≈ 128), BPM 모르는 곡은 뒤로
        let items: [(String, Double?)] = [("a", 140), ("b", nil), ("c", 64), ("d", 124), ("e", 131)]
        let sorted = AutoMix.sortedByBPM(items, startBPM: 125, bpm: { $0.1 })
        #expect(sorted.map(\.0) == ["d", "c", "e", "a", "b"])
        let noStart = AutoMix.sortedByBPM(items, startBPM: nil, bpm: { $0.1 })
        #expect(noStart.first?.0 == "a")
    }

    @Test func 끝_무음_기준과_고음_걷기() {
        // 8초까지 큰 소리, 8~9초 작은 소리(0.05), 그 뒤 무음
        let peaks = [Float](repeating: 0.5, count: 800) + [Float](repeating: 0.05, count: 100)
            + [Float](repeating: 0, count: 100)
        let w = Waveform(peaks: peaks, peaksPerSecond: 100)
        #expect(abs(AutoMix.soundEnd(waveform: w, duration: 10, silenceLevel: AutoMix.Silence.normal.level) - 9) < 0.02)
        #expect(abs(AutoMix.soundEnd(waveform: w, duration: 10, silenceLevel: AutoMix.Silence.high.level) - 8) < 0.02)
        #expect(AutoMix.highsFirstLevel(progress: 0, from: 2) == 2)
        #expect(AutoMix.highsFirstLevel(progress: 0.25, from: 0) == Deck.eqRange.lowerBound / 2)
        #expect(AutoMix.highsFirstLevel(progress: 0.8, from: 0) == Deck.eqRange.lowerBound)
    }

    @Test func 찍어둔_믹스_지점으로_넘기고_고음을_먼저_걷음() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("djjk-automix-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let memory = TrackMemory(fileURL: dir.appendingPathComponent("tracks.json"))
        let mixer = Mixer(memory: memory)
        let a = mixer.deckA, b = mixer.deckB
        a.volume = 0; b.volume = 0
        let one = try makeBeatFile(bpm: 120, firstBeat: 0.0, seconds: 20)
        let two = try makeBeatFile(bpm: 122, firstBeat: 0.2, seconds: 12)
        let auto = AutoMix(mixer: mixer, memory: memory)
        auto.transitionBeats = 8
        auto.style = .highsFirst
        auto.add([.init(url: one, title: "하나", artist: ""), .init(url: two, title: "둘", artist: "")])
        auto.start()
        try await wait({ a.beatGrid != nil && b.beatGrid != nil && a.waveform != nil && b.waveform != nil }, seconds: 10)
        // 나갈 곳 = 하나의 8초, 들어올 곳 = 둘의 2.2초(박 위)
        a.seek(to: 8.01)
        auto.setMixOut(a)
        #expect(abs((auto.mixOut(for: one) ?? 0) - 8) < 0.01)
        b.seek(to: 2.21)
        auto.setMixIn(b)
        let entry = auto.mixIn(for: two) ?? 0
        #expect(abs(entry - 2.2) < 0.1)                  // 분석한 박 위치(만든 박과 수십 ms 다를 수 있음)
        if let g = b.beatGrid {
            var ph = g.phase(at: entry); ph -= ph.rounded()
            #expect(abs(ph) < 0.01, "들어올 곳은 박 위에")
        }
        let plan = AutoMix.plan(from: a, to: b, beats: 8, mixOut: auto.mixOut(for: one))
        #expect(plan.synced && abs(plan.mixStart - 8) < 0.01 && abs(plan.length - 4) < 0.01)

        a.seek(to: 7)
        var startedAt: Double?, bEntry: Double?, sawHighsDown = false
        let end = Date().addingTimeInterval(10)
        while Date() < end, auto.currentDeck !== b {
            if case .mixing(let p) = auto.phase {
                if startedAt == nil { startedAt = a.currentTime; bEntry = b.currentTime }
                if p > 0.2 && p < 0.5 && a.eqHigh < -3 { sawHighsDown = true }
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(abs((startedAt ?? 0) - 8) < 0.3, "나갈 곳(8초)에서 넘기기 시작: \(startedAt ?? -1)")
        #expect(abs((bEntry ?? 0) - entry) < 0.4, "들어올 곳에서 시작: \(bEntry ?? -1)")
        #expect(sawHighsDown, "앞 절반 동안 나가는 곡 고음을 걷어야 함")
        #expect(auto.currentDeck === b)
        #expect(a.eqHigh == 0 && a.eqLow == 0 && b.eqLow == 0)
        auto.stop()
        a.stop(); b.stop()
    }

    @Test func 대기열_순서_바꾸기와_빼기() {
        let auto = AutoMix(mixer: Mixer())
        let u = { (n: String) in URL(fileURLWithPath: "/없음/\(n).wav") }
        auto.add([.init(url: u("1"), title: "1", artist: ""), .init(url: u("2"), title: "2", artist: ""),
                  .init(url: u("3"), title: "3", artist: "")])
        auto.move(auto.queue[2].id, by: -1)
        #expect(auto.queue.map(\.title) == ["1", "3", "2"])
        auto.remove(auto.queue[0].id)
        #expect(auto.queue.map(\.title) == ["3", "2"])
        auto.start()    // 첫 곡을 열 수 없으면 켜지지 않음
        #expect(!auto.isOn)
        auto.clear()
        auto.start()
        #expect(!auto.isOn && auto.status.contains("담아"))
    }

    @Test func 같은_곡은_대기열에_한_번만() {
        let auto = AutoMix(mixer: Mixer())
        let x = URL(fileURLWithPath: "/없음/밈.m4a"), y = URL(fileURLWithPath: "/없음/첫느낌.m4a")
        // 한 번에 같은 곡이 두 번 섞여 와도, 이미 담긴 곡을 다시 담아도 한 번만
        #expect(auto.add([.init(url: x, title: "밈", artist: ""), .init(url: x, title: "밈", artist: "")]) == 1)
        #expect(auto.add([.init(url: x, title: "밈", artist: ""), .init(url: y, title: "첫 느낌", artist: "")]) == 1)
        #expect(auto.add([.init(url: URL(fileURLWithPath: "/없음/./밈.m4a"), title: "밈", artist: "")]) == 0)
        #expect(auto.queue.map(\.title) == ["밈", "첫 느낌"])
        // 빼고 나면 다시 담을 수 있음
        auto.remove(auto.queue[0].id)
        #expect(auto.add([.init(url: x, title: "밈", artist: "")]) == 1)
        #expect(auto.queue.map(\.title) == ["첫 느낌", "밈"])
    }
}
