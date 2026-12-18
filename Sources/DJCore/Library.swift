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
    /// 분석한 BPM. 아직 모르면 nil
    public var bpm: Double?
    public var analysis: AnalysisState = .notYet

    public enum AnalysisState: Sendable, Hashable { case notYet, analyzing, done, failed }

    public init(url: URL, title: String, artist: String = "", duration: Double? = nil) {
        self.id = url
        self.title = title
        self.artist = artist
        self.duration = duration
    }

    /// 정렬용(모르면 -1)
    public var durationSortKey: Double { duration ?? -1 }
    public var bpmSortKey: Double { bpm ?? -1 }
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
    /// "BPM 모두 분석" 진행 중
    public private(set) var isAnalyzingAll = false

    /// 분석한 박자 격자(곡 파일별). 앱을 끄면 사라진다(저장은 다음 단계).
    @ObservationIgnored public private(set) var beatGrids: [URL: BeatGrid] = [:]
    @ObservationIgnored private var failed: Set<URL> = []

    @ObservationIgnored private var scanToken = 0
    @ObservationIgnored private var analyzeToken = 0

    public init() {}

    /// 덱이 분석했거나 사용자가 고친 박자 격자를 기록하고 목록에 보인다.
    public func record(_ grid: BeatGrid?, for url: URL) {
        if let grid { beatGrids[url] = grid; failed.remove(url) } else { failed.insert(url) }
        if let i = tracks.firstIndex(where: { $0.id == url }) {
            tracks[i].bpm = grid?.bpm
            tracks[i].analysis = grid == nil ? .failed : .done
        }
    }

    /// 아직 분석하지 않은 곡의 BPM 을 하나씩 분석한다(한 번 더 부르면 멈춤).
    public func analyzeAll() {
        if isAnalyzingAll { stopAnalyzing(); return }
        analyzeToken += 1
        let token = analyzeToken
        isAnalyzingAll = true
        Task { [weak self] in
            while let self, self.analyzeToken == token,
                  let url = self.tracks.first(where: { $0.analysis == .notYet })?.url {
                self.setState(.analyzing, for: url)
                let grid = await Task.detached(priority: .utility) { try? BPMAnalyzer.analyze(url: url) }.value
                guard self.analyzeToken == token else {
                    if self.tracks.first(where: { $0.id == url })?.analysis == .analyzing { self.setState(.notYet, for: url) }
                    return
                }
                self.record(grid, for: url)
            }
            if let self, self.analyzeToken == token { self.isAnalyzingAll = false }
        }
    }

    public func stopAnalyzing() {
        analyzeToken += 1
        isAnalyzingAll = false
        for i in tracks.indices where tracks[i].analysis == .analyzing { tracks[i].analysis = .notYet }
    }

    private func setState(_ s: Track.AnalysisState, for url: URL) {
        if let i = tracks.firstIndex(where: { $0.id == url }) { tracks[i].analysis = s }
    }

    /// 새로 읽은 곡 목록에 이미 분석한 결과를 붙인다.
    private func withKnownAnalysis(_ t: Track) -> Track {
        var t = t
        if let g = beatGrids[t.url] { t.bpm = g.bpm; t.analysis = .done }
        else if failed.contains(t.url) { t.analysis = .failed }
        return t
    }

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
        if isAnalyzingAll { stopAnalyzing() }

        Task { [weak self] in
            let urls = await Task.detached(priority: .userInitiated) { Library.findAudioFiles(in: folder) }.value
            guard let self, self.scanToken == token else { return }
            self.tracks = urls.map { self.withKnownAnalysis(Track(url: $0, title: $0.deletingPathExtension().lastPathComponent)) }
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
