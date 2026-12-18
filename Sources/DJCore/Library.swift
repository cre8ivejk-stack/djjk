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
    /// 폴더에 들어온 날(Finder 의 '추가된 날짜', 없으면 만든 날). 모르면 nil
    public var added: Date?

    public enum AnalysisState: Sendable, Hashable { case notYet, analyzing, done, failed }

    public init(url: URL, title: String, artist: String = "", duration: Double? = nil, added: Date? = nil) {
        self.id = url
        self.title = title
        self.artist = artist
        self.duration = duration
        self.added = added
    }

    /// 정렬용(모르면 -1)
    public var durationSortKey: Double { duration ?? -1 }
    public var bpmSortKey: Double { bpm ?? -1 }
    public var addedSortKey: Double { added?.timeIntervalSince1970 ?? -1 }

    /// '새로' 표시를 붙이는 기간(하루)
    public static let newPeriod: TimeInterval = 24 * 60 * 60

    /// 하루 안에 들어온 곡이면 true ('새로' 표시)
    public func isNew(now: Date = Date()) -> Bool {
        guard let added else { return false }
        let age = now.timeIntervalSince(added)
        return age >= -60 && age < Self.newPeriod
    }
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

    /// 분석한 박자 격자(곡 파일별). 이번에 분석한 것만 담고, 저장된 것은 memory 에서 찾는다(knownGrid).
    @ObservationIgnored public private(set) var beatGrids: [URL: BeatGrid] = [:]
    @ObservationIgnored private var failed: Set<URL> = []
    /// 곡별 정보 저장소(없으면 앱을 끌 때 사라짐)
    @ObservationIgnored public let memory: TrackMemory?

    @ObservationIgnored private var scanToken = 0
    @ObservationIgnored private var analyzeToken = 0

    public init(memory: TrackMemory? = nil) {
        self.memory = memory
    }

    /// 이번에 분석했거나 저장해 둔 박자 격자
    public func knownGrid(for url: URL) -> BeatGrid? {
        beatGrids[url] ?? memory?.saved(for: url)?.beatGrid
    }

    /// 덱이 분석했거나 사용자가 고친 박자 격자를 기록하고 목록에 보인다(저장소가 있으면 저장도).
    public func record(_ grid: BeatGrid?, for url: URL) {
        if let grid {
            beatGrids[url] = grid
            failed.remove(url)
            memory?.update(url) { $0.setBeatGrid(grid) }
        } else { failed.insert(url) }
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

    /// BPM 분석이 끝난(찾았거나 못 찾은) 곡 수 — "12/80곡" 진행 표시용
    public var analyzedCount: Int {
        tracks.reduce(0) { $0 + ($1.analysis == .done || $1.analysis == .failed ? 1 : 0) }
    }

    /// 아직 BPM 을 모르는 곡 수
    public var unanalyzedCount: Int {
        tracks.reduce(0) { $0 + ($1.analysis == .notYet ? 1 : 0) }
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
        if let g = knownGrid(for: t.url) { t.bpm = g.bpm; t.analysis = .done }
        else if failed.contains(t.url) { t.analysis = .failed }
        return t
    }

    /// 지난번에 고른 음악 폴더가 있으면 다시 읽는다(없어도 받은 곡 폴더는 읽는다).
    public func restoreLastFolder() {
        if let path = UserDefaults.standard.string(forKey: Self.folderKey) {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            if FileManager.default.fileExists(atPath: url.path) { scan(folder: url); return }
        }
        if downloadsFolderURL != nil { rescan() }
    }

    public func scan(folder: URL) {
        folderURL = folder
        UserDefaults.standard.set(folder.path, forKey: Self.folderKey)
        rescan()
    }

    // MARK: 받은 곡 폴더 (유튜브에서 받은 곡이 들어오는 곳, 늘 함께 보이고 지켜봄)

    public private(set) var downloadsFolderURL: URL?
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var watchRefreshPending = false

    /// 받은 곡 폴더를 정하고 지켜보기 시작한다. 폴더가 없으면 만든다.
    public func setDownloadsFolder(_ folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        downloadsFolderURL = folder
        startWatching(folder)
        rescan()
    }

    private func startWatching(_ folder: URL) {
        watcher?.cancel()
        watcher = nil
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete],
                                                            queue: .main)
        src.setEventHandler { [weak self, weak src] in
            let gone = src.map { !$0.data.intersection([.delete, .rename]).isEmpty } ?? false
            MainActor.assumeIsolated {
                guard let self else { return }
                if gone, let f = self.downloadsFolderURL {
                    // 폴더가 지워지거나 이름이 바뀌면 같은 자리에 다시 만들고 새로 지켜본다
                    try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
                    self.startWatching(f)
                }
                self.scheduleWatchRefresh()
            }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
    }

    /// 폴더가 바뀌면 잠깐(0.5초) 모았다가 한 번에 반영한다
    private func scheduleWatchRefresh() {
        guard !watchRefreshPending else { return }
        watchRefreshPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated {
                self?.watchRefreshPending = false
                self?.refreshDownloads()
            }
        }
    }

    /// 받은 곡 폴더의 새 곡을 넣고, 없어진 곡을 뺀다(다른 곡의 분석·순서는 그대로)
    /// 받은 곡 폴더는 맨 위 칸만 본다(파일 훑기는 뒤에서 해 화면을 막지 않음).
    public func refreshDownloads() {
        guard let folder = downloadsFolderURL, !isScanning else { return }
        Task { [weak self] in
            let found = await Task.detached(priority: .utility) {
                Set(Library.findAudioFiles(in: folder, recursive: false).map(\.standardizedFileURL))
            }.value
            guard let self, !self.isScanning, self.downloadsFolderURL == folder else { return }
            let dir = folder.standardizedFileURL
            // 받은 곡 폴더(맨 위 칸)에서 사라진 곡 빼기
            self.tracks.removeAll { t in
                let p = t.url.standardizedFileURL
                return p.deletingLastPathComponent() == dir && !found.contains(p)
            }
            for url in found.sorted(by: { $0.path < $1.path })
            where !self.tracks.contains(where: { $0.url.standardizedFileURL == url }) {
                self.addFile(url)
            }
        }
    }

    /// 곡 하나를 목록에 넣고(이미 있으면 그대로) 곡 정보를 읽어 채운다.
    public func addFile(_ url: URL) {
        let url = url.standardizedFileURL
        guard Self.isAudioFile(url) else { return }
        if !tracks.contains(where: { $0.url.standardizedFileURL == url }) {
            tracks.append(withKnownAnalysis(Track(url: url, title: url.deletingPathExtension().lastPathComponent,
                                                  added: Self.addedDate(of: url))))
        }
        Task { [weak self] in
            let info = await Library.readInfo(url: url)
            guard let self, let i = self.tracks.firstIndex(where: { $0.url.standardizedFileURL == url }) else { return }
            if let t = info.title, !t.isEmpty { self.tracks[i].title = t }
            if let a = info.artist { self.tracks[i].artist = a }
            self.tracks[i].duration = info.duration
        }
    }

    /// 곡 목록이 읽는 소리 파일인지(받는 중 파일은 숨김 임시 폴더에 있어 따로 거르지 않음)
    public nonisolated static func isAudioFile(_ url: URL) -> Bool {
        audioExtensions.contains(url.pathExtension.lowercased())
    }

    /// 음악 폴더와 받은 곡 폴더를 다시 읽는다.
    public func rescan() {
        // (폴더, 하위 폴더까지 볼지): 음악 폴더는 하위까지, 받은 곡 폴더는 맨 위 칸만
        let folders = [folderURL.map { ($0, true) }, downloadsFolderURL.map { ($0, false) }].compactMap { $0 }
        guard !folders.isEmpty else { return }
        scanToken += 1
        let token = scanToken
        isScanning = true
        if isAnalyzingAll { stopAnalyzing() }

        Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { () -> [(URL, Date?)] in
                var seen = Set<URL>()
                var all: [(URL, Date?)] = []
                for (f, recursive) in folders {
                    for u in Library.findAudioFiles(in: f, recursive: recursive) {
                        let s = u.standardizedFileURL
                        if seen.insert(s).inserted { all.append((s, Library.addedDate(of: s))) }
                    }
                }
                return all
            }.value
            guard let self, self.scanToken == token else { return }
            let urls = found.map(\.0)
            self.tracks = found.map { url, added in
                self.withKnownAnalysis(Track(url: url, title: url.deletingPathExtension().lastPathComponent, added: added))
            }
            // 곡 정보(제목·아티스트·길이)를 하나씩 채운다
            for url in urls {
                let info = await Library.readInfo(url: url)
                guard self.scanToken == token else { return }
                guard let i = self.tracks.firstIndex(where: { $0.id == url }) else { continue }
                if let t = info.title, !t.isEmpty { self.tracks[i].title = t }
                if let a = info.artist { self.tracks[i].artist = a }
                self.tracks[i].duration = info.duration
            }
            self.isScanning = false
            // 읽는 동안 받은 곡 폴더에 새로 들어온 곡도 넣는다
            self.refreshDownloads()
        }
    }

    public nonisolated static func findAudioFiles(in folder: URL, recursive: Bool = true) -> [URL] {
        var options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        if !recursive { options.insert(.skipsSubdirectoryDescendants) }
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                      options: options) else { return [] }
        var result: [URL] = []
        for case let url as URL in e where isAudioFile(url) {
            result.append(url)
        }
        return result.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// 파일이 폴더에 들어온 날: Finder 의 '추가된 날짜'(옮겨 온 때), 없으면 만든 날
    public nonisolated static func addedDate(of url: URL) -> Date? {
        let v = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey])
        return v?.addedToDirectoryDate ?? v?.creationDate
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
