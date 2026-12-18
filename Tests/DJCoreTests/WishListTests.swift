import Foundation
import Testing
@testable import DJCore

/// 구할 곡 메모 시험. 저장 파일은 시험마다 임시 폴더에 만든다.
@MainActor
struct WishListTests {
    let dir: URL
    var fileURL: URL { dir.appendingPathComponent("wishlist.json") }

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("djjk-wish-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    @Test func addEditDeleteSurvivesRestart() throws {
        let w1 = WishList(fileURL: fileURL)
        let a = try #require(w1.add(title: "  Strobe ", artist: "deadmau5", note: "라디오에서 들음"))
        let b = try #require(w1.add(title: "Fade", artist: "Alan Walker"))
        #expect(w1.add(title: "   ") == nil)                 // 제목 없으면 안 적음
        #expect(w1.items.map(\.id) == [b.id, a.id])            // 새로 적은 곡이 위
        #expect(a.title == "Strobe")                           // 앞뒤 빈칸 정리

        var edited = a
        edited.note = "8분짜리 원곡으로"
        w1.update(edited)
        w1.setFound(b.id, true)

        // 앱을 다시 켠 것처럼 새로 읽는다
        let w2 = WishList(fileURL: fileURL)
        #expect(w2.items.map(\.title) == ["Fade", "Strobe"])
        #expect(w2.items[1].note == "8분짜리 원곡으로")
        #expect(w2.items[0].found)

        w2.remove(b.id)
        let w3 = WishList(fileURL: fileURL)
        #expect(w3.items.map(\.title) == ["Strobe"])
    }

    @Test func emptyTitleEditIsIgnored() throws {
        let w = WishList(fileURL: nil)
        var a = try #require(w.add(title: "곡"))
        a.title = "  "
        w.update(a)
        #expect(w.items.first?.title == "곡")
    }

    @Test func searchQueryJoinsArtistAndTitle() {
        #expect(WishItem(title: "Strobe", artist: "deadmau5").searchQuery == "deadmau5 Strobe")
        #expect(WishItem(title: "Strobe").searchQuery == "Strobe")
        #expect(WishItem(title: "아무 노래", artist: " 지코 ").searchQuery == "지코 아무 노래")
    }

    @Test func brokenFileIsKeptAside() throws {
        try Data("{ 망가진".utf8).write(to: fileURL)
        let w = WishList(fileURL: fileURL)
        #expect(w.items.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names.contains { $0.hasPrefix("wishlist-읽지못함-") })
    }

    @Test func noFileMeansNoSave() throws {
        let w = WishList(fileURL: nil)
        w.add(title: "곡")
        #expect(w.items.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    /// 메모에서 찾은 결과로 받은 곡은 다 받으면 저절로 '구했어요'
    @Test func downloadFromWishMarksFound() throws {
        let w = WishList(fileURL: fileURL)
        let a = try #require(w.add(title: "Fade", artist: "Alan Walker"))
        let b = try #require(w.add(title: "Strobe"))
        w.link(videoID: "vid1", to: a.id)

        #expect(w.downloadFinished(videoID: "other") == nil)    // 잇지 않은 영상은 그대로
        #expect(w.items.allSatisfy { !$0.found })
        #expect(w.downloadFinished(videoID: "vid1")?.id == a.id)
        #expect(w.items.first { $0.id == a.id }?.found == true)
        #expect(w.items.first { $0.id == b.id }?.found == false)
        #expect(w.downloadFinished(videoID: "vid1") == nil)     // 한 번만

        // 저장도 된다
        let w2 = WishList(fileURL: fileURL)
        #expect(w2.items.first { $0.id == a.id }?.found == true)

        // 지운 메모와는 이어지지 않는다
        w.link(videoID: "vid2", to: b.id)
        w.remove(b.id)
        #expect(w.downloadFinished(videoID: "vid2") == nil)
        w.link(videoID: "vid3", to: UUID())
        #expect(w.downloadFinished(videoID: "vid3") == nil)
    }
}

/// 곡 목록 '새로' 표시·더한 날
@MainActor
struct TrackAddedTests {
    @Test func newWithinOneDay() {
        let now = Date()
        let url = URL(fileURLWithPath: "/tmp/a.m4a")
        #expect(Track(url: url, title: "a", added: now.addingTimeInterval(-3600)).isNew(now: now))
        #expect(!Track(url: url, title: "a", added: now.addingTimeInterval(-25 * 3600)).isNew(now: now))
        #expect(!Track(url: url, title: "a").isNew(now: now))
        #expect(Track(url: url, title: "a").addedSortKey == -1)
    }

    @Test func addedDateReadsFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("djjk-added-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("x.wav")
        try Data([0]).write(to: f)
        let d = try #require(Library.addedDate(of: f))
        #expect(abs(d.timeIntervalSinceNow) < 60)
    }

    @Test func analyzedCounts() {
        let lib = Library()
        #expect(lib.analyzedCount == 0 && lib.unanalyzedCount == 0)
    }
}
