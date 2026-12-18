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
}
