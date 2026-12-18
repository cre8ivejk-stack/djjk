import Foundation
import Observation

/// '구할 곡 메모'의 곡 하나: 나중에 구하고 싶은 곡을 적어 둔다.
public struct WishItem: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var artist: String
    public var note: String
    /// 구했으면 체크(목록에는 남겨 두고 흐리게 보인다)
    public var found: Bool
    public var added: Date

    public init(id: UUID = UUID(), title: String, artist: String = "", note: String = "",
                found: Bool = false, added: Date = Date()) {
        self.id = id
        self.title = title
        self.artist = artist
        self.note = note
        self.found = found
        self.added = added
    }

    /// 유튜브 찾기에 넘길 검색어: "아티스트 제목"
    public var searchQuery: String {
        [artist, title]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

/// 구할 곡 메모 목록. JSON 파일 하나에 담고, 바뀔 때마다 바로 쓴다(곡 수가 적어 가볍다).
/// fileURL 이 nil 이면 저장하지 않는다(시험용).
@MainActor
@Observable
public final class WishList {
    public nonisolated static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("djjk", isDirectory: true).appendingPathComponent("wishlist.json")
    }

    private struct FileBody: Codable {
        var version: Int
        var items: [WishItem]
    }

    /// 새로 적은 곡이 위로 오는 순서
    public private(set) var items: [WishItem] = []
    @ObservationIgnored public let fileURL: URL?

    public init(fileURL: URL? = WishList.defaultFileURL) {
        self.fileURL = fileURL
        load()
    }

    /// 곡을 적는다. 제목이 비면 적지 않고 nil.
    @discardableResult
    public func add(title: String, artist: String = "", note: String = "") -> WishItem? {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let item = WishItem(title: t,
                            artist: artist.trimmingCharacters(in: .whitespacesAndNewlines),
                            note: note.trimmingCharacters(in: .whitespacesAndNewlines))
        items.insert(item, at: 0)
        save()
        return item
    }

    /// 적어 둔 곡을 고친다. 제목을 비우면 고치지 않는다.
    public func update(_ item: WishItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        var v = item
        v.title = v.title.trimmingCharacters(in: .whitespacesAndNewlines)
        v.artist = v.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        v.note = v.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.title.isEmpty, items[i] != v else { return }
        items[i] = v
        save()
    }

    public func setFound(_ id: WishItem.ID, _ found: Bool) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].found != found else { return }
        items[i].found = found
        save()
    }

    public func remove(_ id: WishItem.ID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items.remove(at: i)
        links = links.filter { $0.value != id }
        save()
    }

    // MARK: 메모에서 찾아 받은 곡은 자동으로 '구했어요'

    /// 받기 중인 유튜브 영상 id → 그 곡을 찾게 한 메모(앱을 끄면 잊음)
    @ObservationIgnored private var links: [String: WishItem.ID] = [:]

    /// 메모의 [유튜브에서 찾기]로 찾은 결과에서 받기를 시작했을 때 이어 둔다
    public func link(videoID: String, to id: WishItem.ID) {
        guard items.contains(where: { $0.id == id }) else { return }
        links[videoID] = id
    }

    /// 이어 둔 영상을 다 받았으면 그 메모를 '구했어요'로 바꾼다. 바꾼 메모를 돌려준다
    @discardableResult
    public func downloadFinished(videoID: String) -> WishItem? {
        guard let id = links.removeValue(forKey: videoID),
              let i = items.firstIndex(where: { $0.id == id }) else { return nil }
        setFound(id, true)
        return items[i]
    }

    private func load() {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let body = try? dec.decode(FileBody.self, from: data) {
            items = body.items
        } else {
            // 읽을 수 없는 파일은 덮어쓰지 않게 옆에 옮겨 둔다
            let f = DateFormatter()
            f.dateFormat = "yyyyMMdd-HHmmss"
            let backup = fileURL.deletingLastPathComponent()
                .appendingPathComponent("wishlist-읽지못함-\(f.string(from: Date())).json")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
        }
    }

    private func save() {
        guard let fileURL else { return }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(FileBody(version: 1, items: items)) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
