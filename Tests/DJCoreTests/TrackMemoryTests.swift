import Foundation
import Testing
@testable import DJCore

/// 곡 정보 저장(BPM·큐·핫큐·루프) 시험. 저장 파일은 시험마다 임시 폴더에 만든다.
@MainActor
struct TrackMemoryTests {
    let dir: URL
    var storeURL: URL { dir.appendingPathComponent("tracks.json") }

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("djjk-memory-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    @Test func savesAndReadsBack() throws {
        let url = URL(fileURLWithPath: "/없는/폴더/../폴더/곡.m4a")
        let m1 = TrackMemory(fileURL: storeURL)
        m1.update(url) {
            $0.setBeatGrid(BeatGrid(bpm: 90, firstBeat: 0.25))
            $0.cuePoint = 1.5
            $0.hotCues = [2, nil, 7.5, nil]
            $0.loop = SavedLoop(LoopRegion(start: 4, end: 6, beats: 4))
            $0.loopBeats = 4
        }
        m1.flush()
        #expect(FileManager.default.fileExists(atPath: storeURL.path))

        // 앱을 다시 켠 것처럼 새로 읽는다. 같은 곳을 가리키는 경로면 같은 곡으로 본다
        let m2 = TrackMemory(fileURL: storeURL)
        let s = m2.saved(for: URL(fileURLWithPath: "/없는/폴더/곡.m4a"))
        #expect(s?.beatGrid == BeatGrid(bpm: 90, firstBeat: 0.25))
        #expect(s?.cuePoint == 1.5)
        #expect(s?.hotCues == [2, nil, 7.5, nil])
        #expect(s?.loop?.region == LoopRegion(start: 4, end: 6, beats: 4))
    }

    @Test func brokenFileIsKeptAside() throws {
        try Data("{ 망가진".utf8).write(to: storeURL)
        let m = TrackMemory(fileURL: storeURL)
        #expect(m.tracks.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: storeURL.path))   // 덮어쓰지 않게 옆으로 옮김
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names.contains { $0.hasPrefix("tracks-읽지못함-") })
    }

    /// 덱에서 BPM 을 ÷2 로 고치고 큐·핫큐·루프를 정한 뒤, 앱을 다시 켠 것처럼 새 덱에 같은 곡을 올리면 그대로 돌아온다
    @Test func deckRestoresAfterRestart() async throws {
        let song = try makeBeatFile(bpm: 120, firstBeat: 0, seconds: 12)
        do {
            let m = TrackMemory(fileURL: storeURL)
            let mixer = Mixer(memory: m)
            let deck = mixer.deckA
            deck.volume = 0
            deck.load(url: song, knownBeatGrid: BeatGrid(bpm: 120, firstBeat: 0))
            deck.halveBPM()                          // 60 BPM → 박 간격 1초
            deck.seek(to: 1.0); deck.cue()           // 큐 1초
            deck.seek(to: 2.0); deck.setHotCue(0)    // 핫큐 1 = 2초
            deck.seek(to: 5.0); deck.setHotCue(2)    // 핫큐 3 = 5초
            deck.seek(to: 3.0); deck.setLoop(beats: 2)   // 루프 3~5초
            #expect(deck.loop == LoopRegion(start: 3, end: 5, beats: 2))
            m.flush()
        }

        let m = TrackMemory(fileURL: storeURL)
        let mixer = Mixer(memory: m)
        let deck = mixer.deckB
        deck.volume = 0
        deck.load(url: song)
        #expect(!deck.isAnalyzingBPM)                // 저장된 BPM 을 써서 다시 분석하지 않음
        #expect(deck.bpm == 60)                      // ÷2 로 고친 값이 남음
        #expect(deck.cuePoint == 1.0)
        #expect(deck.currentTime == 1.0)             // 큐 자리에 섬
        #expect(deck.hotCues == [2.0, nil, 5.0, nil])
        #expect(deck.loop == LoopRegion(start: 3, end: 5, beats: 2))
        #expect(deck.loopBeats == 2)

        // 루프 밖으로 옮기면 루프는 풀리지만 저장은 남는다
        deck.seek(to: 8)
        #expect(deck.loop == nil)
        #expect(m.saved(for: song)?.loop != nil)
        // 직접 끄면 저장도 지운다
        deck.exitLoop()
        #expect(m.saved(for: song)?.loop == nil)
        // 핫큐 지우기도 저장된다
        deck.clearHotCue(0)
        #expect(m.saved(for: song)?.hotCues == [nil, nil, 5.0, nil])

        // 다른 곡을 올리면 그 곡 정보로 바뀐다(앞 곡 것이 남지 않음)
        let other = try makeBeatFile(bpm: 128, firstBeat: 0, seconds: 4)
        deck.load(url: other, knownBeatGrid: BeatGrid(bpm: 128, firstBeat: 0))
        #expect(deck.hotCues == [nil, nil, nil, nil])
        #expect(deck.cuePoint == 0)
        #expect(deck.loop == nil && deck.savedLoop == nil)
    }

    /// 루프가 큐 자리보다 앞에 있으면 걸지 않고 저장만 해 둔다(재생하자마자 뒤로 끌려가지 않게)
    @Test func loopBeforeCueIsNotActivated() async throws {
        let song = try makeBeatFile(bpm: 120, firstBeat: 0, seconds: 8)
        let m = TrackMemory(fileURL: storeURL)
        m.update(song) {
            $0.setBeatGrid(BeatGrid(bpm: 120, firstBeat: 0))
            $0.cuePoint = 5
            $0.loop = SavedLoop(LoopRegion(start: 1, end: 3, beats: 4))
        }
        let deck = Mixer(memory: m).deckA
        deck.load(url: song)
        #expect(deck.currentTime == 5)
        #expect(deck.loop == nil)
        #expect(deck.savedLoop == LoopRegion(start: 1, end: 3, beats: 4))
    }

    /// 곡 목록은 저장된 BPM 을 바로 보이고, 다시 분석할 곡으로 치지 않는다
    @Test func libraryShowsSavedBPM() async throws {
        let song = try makeBeatFile(bpm: 120, firstBeat: 0, seconds: 2)
        let m = TrackMemory(fileURL: storeURL)
        m.update(song) { $0.setBeatGrid(BeatGrid(bpm: 87.5, firstBeat: 0)) }
        let lib = Library(memory: m)
        lib.setDownloadsFolder(song.deletingLastPathComponent())
        try await waitUntil { !lib.isScanning && lib.tracks.count == 1 }
        #expect(lib.tracks.first?.bpm == 87.5)
        #expect(lib.tracks.first?.analysis == .done)
        #expect(lib.knownGrid(for: song)?.bpm == 87.5)

        // 곡 목록에서 분석한 결과도 저장된다
        lib.record(BeatGrid(bpm: 100, firstBeat: 0), for: song)
        #expect(m.saved(for: song)?.bpm == 100)
    }
}
