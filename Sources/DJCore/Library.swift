import AVFoundation
import Observation

/// 곡 목록의 곡 하나.
public struct Track: Identifiable, Hashable, Sendable {
    public let id: URL
    public var url: URL { id }
    public var title: String
    public var artist: String
    /// 곡 길이(초). 아직 모르면 nil
    public var duration: Double?

    public init(url: URL, title: String, artist: String = "", duration: Double? = nil) {
        self.id = url
        self.title = title
        self.artist = artist
        self.duration = duration
    }

    /// 정렬용(모르면 -1)
    public var durationSortKey: Double { duration ?? -1 }
}

/// 내 음악 폴더의 곡 목록.
@MainActor
@Observable
public final class Library {
    public nonisolated static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "caf", "alac"]
    private static let folderKey = "musicFolderPath"

    public private(set) var tracks: [Track] = []
    public private(set) var folderURL: URL?
    public private(set) var isScanning = false

    @ObservationIgnored private var scanToken = 0

    public init() {}

    /// 지난번에 고른 음악 폴더가 있으면 다시 읽는다.
    public func restoreLastFolder() {
        guard let path = UserDefaults.standard.string(forKey: Self.folderKey) else { return }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        if FileManager.default.fileExists(atPath: url.path) { scan(folder: url) }
    }

    public func scan(folder: URL) {
        folderURL = folder
        UserDefaults.standard.set(folder.path, forKey: Self.folderKey)
        scanToken += 1
        let token = scanToken
        isScanning = true

        Task { [weak self] in
            let urls = await Task.detached(priority: .userInitiated) { Library.findAudioFiles(in: folder) }.value
            guard let self, self.scanToken == token else { return }
            self.tracks = urls.map { Track(url: $0, title: $0.deletingPathExtension().lastPathComponent) }
            // 곡 정보(제목·아티스트·길이)를 하나씩 채운다
            for url in urls {
                let info = await Library.readInfo(url: url)
                guard self.scanToken == token,
                      let i = self.tracks.firstIndex(where: { $0.id == url }) else { return }
                if let t = info.title, !t.isEmpty { self.tracks[i].title = t }
                if let a = info.artist { self.tracks[i].artist = a }
                self.tracks[i].duration = info.duration
            }
            self.isScanning = false
        }
    }

    public nonisolated static func findAudioFiles(in folder: URL) -> [URL] {
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                      options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var result: [URL] = []
        for case let url as URL in e where audioExtensions.contains(url.pathExtension.lowercased()) {
            result.append(url)
        }
        return result.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    public nonisolated static func readInfo(url: URL) async -> (title: String?, artist: String?, duration: Double?) {
        let asset = AVURLAsset(url: url)
        var title: String?, artist: String?, duration: Double?
        if let d = try? await asset.load(.duration), d.isNumeric { duration = d.seconds }
        if let items = try? await asset.load(.commonMetadata) {
            if let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierTitle).first {
                title = try? await item.load(.stringValue)
            }
            if let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierArtist).first {
                artist = try? await item.load(.stringValue)
            }
        }
        return (title, artist, duration)
    }
}

/// 초를 "3:05" 꼴로
public func formatTime(_ seconds: Double?) -> String {
    guard let s = seconds, s.isFinite, s >= 0 else { return "-:--" }
    let total = Int(s.rounded(.down))
    return String(format: "%d:%02d", total / 60, total % 60)
}
