import Foundation
import Observation

/// 유튜브 주소(또는 검색어)로 소리만 받아 '받은 곡' 폴더에 m4a 로 저장한다.
/// 받기는 홈브루로 설치한 yt-dlp·ffmpeg 를 불러 한다(앱 안에 넣지 않음).
/// 유튜브 로그인 정보(쿠키)·사용자 설정 파일은 넘기지 않는다.
@MainActor
@Observable
public final class YouTubeDownloader {
    /// 받기 하나
    public struct Job: Identifiable, Sendable {
        public let id = UUID()
        public let input: String
        public var title: String?
        public var state: State = .starting
        public var fileURL: URL?
        /// 받는 중 파일을 두는 이 받기만의 임시 폴더
        public var tempFolder: URL?

        public enum State: Sendable, Equatable {
            case starting                 // 곡 찾는 중
            case downloading(Double)      // 0…1
            case finishing                // 소리 뽑기·곡 정보 넣기
            case done
            case failed(String)
            case cancelled
        }

        public var isRunning: Bool {
            switch state {
            case .starting, .downloading, .finishing: return true
            default: return false
            }
        }
    }

    /// 받기 도구 위치
    public struct Tools: Sendable {
        public let ytdlp: URL
        public let ffmpegFolder: URL
    }

    private static let folderKey = "downloadsFolderPath"

    public private(set) var jobs: [Job] = []
    public private(set) var folderURL: URL
    public private(set) var tools: Tools?

    /// 곡을 다 받으면 불린다(곡 목록에 넣기용)
    @ObservationIgnored public var onFinished: ((URL) -> Void)?
    @ObservationIgnored private var processes: [UUID: Process] = [:]

    public init(folder: URL? = nil, tools: Tools? = YouTubeDownloader.findTools()) {
        if let folder {
            folderURL = folder
        } else if let path = UserDefaults.standard.string(forKey: Self.folderKey) {
            folderURL = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            folderURL = Self.defaultFolder
        }
        self.tools = tools
    }

    /// 기본 받은 곡 폴더: ~/Music/djjk 받은 곡
    public nonisolated static var defaultFolder: URL {
        let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music")
        return music.appendingPathComponent("djjk 받은 곡", isDirectory: true)
    }

    public func setFolder(_ url: URL) {
        folderURL = url
        UserDefaults.standard.set(url.path, forKey: Self.folderKey)
    }

    /// 받은 곡 폴더가 없으면 만든다
    @discardableResult
    public func ensureFolder() -> Bool {
        (try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)) != nil
    }

    /// 앱을 다시 켜지 않고 설치 여부를 다시 본다
    public func refreshTools() { tools = Self.findTools() }

    /// 홈브루 기본 위치에서 yt-dlp·ffmpeg 를 찾는다(앱을 Finder 로 켜면 PATH 에 홈브루가 없음)
    public nonisolated static func findTools() -> Tools? {
        let fm = FileManager.default
        for dir in ["/opt/homebrew/bin", "/usr/local/bin"] {
            let y = URL(fileURLWithPath: dir).appendingPathComponent("yt-dlp")
            let f = URL(fileURLWithPath: dir).appendingPathComponent("ffmpeg")
            if fm.isExecutableFile(atPath: y.path), fm.isExecutableFile(atPath: f.path) {
                return Tools(ytdlp: y, ffmpegFolder: URL(fileURLWithPath: dir, isDirectory: true))
            }
        }
        return nil
    }

    // MARK: 받기

    /// 주소나 검색어로 받기 시작. 검색어면 첫 번째 결과를 받는다.
    @discardableResult
    public func start(_ rawInput: String) -> Job.ID? {
        let input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }
        var job = Job(input: input)
        guard let tools else {
            job.state = .failed("받기 도구(yt-dlp·ffmpeg)가 설치돼 있지 않아요")
            jobs.insert(job, at: 0)
            return job.id
        }
        guard ensureFolder() else {
            job.state = .failed("받은 곡 폴더를 만들 수 없어요")
            jobs.insert(job, at: 0)
            return job.id
        }
        // 받는 중 파일은 받기마다 따로 둔 숨김 임시 폴더에 두고, 다 되면 도구가 받은 곡 폴더로 옮긴다.
        // 그래서 곡 목록에는 다 된 파일만 들어오고, 취소하면 이 폴더만 지우면 된다.
        let temp = folderURL.appendingPathComponent(Self.tempFolderName, isDirectory: true)
            .appendingPathComponent(job.id.uuidString, isDirectory: true)
        job.tempFolder = temp
        jobs.insert(job, at: 0)
        let id = job.id

        let p = Process()
        p.executableURL = tools.ytdlp
        p.arguments = Self.arguments(input: input, folder: folderURL, tempFolder: temp, ffmpegFolder: tools.ffmpegFolder)
        p.environment = Self.environment(tools: tools)
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            update(id) { $0.state = .failed("받기 도구를 실행하지 못했어요: \(error.localizedDescription)") }
            return id
        }
        processes[id] = p

        // 출력은 한 줄기(스레드)에서만 차례로 읽고, 출력이 끝나고 도구가 끝난 뒤에야 끝 처리를 보낸다.
        // 줄 처리와 끝 처리를 같은 메인 대기열에 차례로 넣으므로 끝 처리가 마지막 줄보다 먼저 오지 않는다.
        let handle = out.fileHandleForReading
        Thread.detachNewThread { [weak self] in
            let reader = LineReader { line in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.handle(line: line, job: id) } }
            }
            while true {
                let data = handle.availableData
                if data.isEmpty { break }
                reader.feed(data)
            }
            reader.flush()
            p.waitUntilExit()
            let status = p.terminationStatus
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.finish(job: id, status: status) } }
        }
        return id
    }

    public func cancel(_ id: Job.ID) {
        guard let p = processes[id] else { return }
        update(id) { $0.state = .cancelled }
        p.terminate()
    }

    /// 앱을 끌 때: 돌고 있는 받기를 모두 멈추고 임시 파일을 지운다
    public func cancelAll() {
        for (id, p) in processes {
            update(id) { $0.state = .cancelled }
            p.terminate()
        }
        for (id, p) in processes {
            p.waitUntilExit()
            if let temp = jobs.first(where: { $0.id == id })?.tempFolder { Self.removeTemp(temp) }
        }
        processes.removeAll()
    }

    /// 받는 중인 것이 있는지(받은 곡 폴더를 바꾸지 못하게)
    public var isBusy: Bool { jobs.contains { $0.isRunning } }

    /// 끝난 받기를 목록에서 지운다(파일은 그대로)
    public func clearFinished() {
        jobs.removeAll { !$0.isRunning && processes[$0.id] == nil }
    }

    @ObservationIgnored private var lastError: [UUID: String] = [:]

    private func handle(line: String, job id: Job.ID) {
        guard let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].state != .cancelled else { return }
        switch Self.parse(line: line) {
        case .title(let t): jobs[i].title = t
        // 다 받으면(100%) 소리 뽑기·곡 정보 넣기 단계로 본다(조용히 모드라 그 단계 줄이 안 나옴)
        case .progress(let v): jobs[i].state = v >= 1 ? .finishing : .downloading(v)
        case .finishing: jobs[i].state = .finishing
        case .file(let url): jobs[i].fileURL = url
        case .error(let msg): lastError[id] = msg
        case nil: break
        }
    }

    private func finish(job id: Job.ID, status: Int32) {
        processes[id] = nil
        let err = lastError.removeValue(forKey: id)
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        if let temp = jobs[i].tempFolder { Self.removeTemp(temp) }
        if jobs[i].state == .cancelled { return }
        if status == 0, let url = jobs[i].fileURL, FileManager.default.fileExists(atPath: url.path) {
            jobs[i].state = .done
            onFinished?(url)
        } else {
            jobs[i].state = .failed(Self.friendly(error: err, status: status))
        }
    }

    private func update(_ id: Job.ID, _ f: (inout Job) -> Void) {
        if let i = jobs.firstIndex(where: { $0.id == id }) { f(&jobs[i]) }
    }

    /// 받은 곡 폴더 안 숨김 임시 폴더 이름(점으로 시작해 곡 목록이 읽지 않음)
    public nonisolated static let tempFolderName = ".djjk-받는중"

    /// 이 받기의 임시 폴더만 지우고, 임시 폴더 묶음이 비면 그것도 지운다
    nonisolated static func removeTemp(_ temp: URL) {
        let fm = FileManager.default
        try? fm.removeItem(at: temp)
        let parent = temp.deletingLastPathComponent()
        if parent.lastPathComponent == tempFolderName,
           let rest = try? fm.contentsOfDirectory(atPath: parent.path), rest.allSatisfy({ $0 == ".DS_Store" }) {
            try? fm.removeItem(at: parent)
        }
    }

    /// 도구에 넘기는 환경 값: 꼭 필요한 것만(로그인·설정 관련 값이 섞이지 않게)
    nonisolated static func environment(tools: Tools) -> [String: String] {
        let src = ProcessInfo.processInfo.environment
        var env: [String: String] = [
            "PATH": tools.ffmpegFolder.path + ":/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG": "en_US.UTF-8",
            "LC_ALL": "en_US.UTF-8",
            "PYTHONIOENCODING": "utf-8",   // Finder 로 켠 앱은 LANG 이 비어 한글 제목이 깨질 수 있음
            "PYTHONUNBUFFERED": "1",
        ]
        for k in ["HOME", "TMPDIR", "USER"] { if let v = src[k] { env[k] = v } }
        return env
    }

    // MARK: 도구에 넘길 값·출력 읽기 (시험용으로 공개)

    /// 주소처럼 보이면 그대로, 아니면 유튜브 검색 첫 결과
    public nonisolated static func target(for input: String) -> String {
        let lower = input.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return input }
        if lower.hasPrefix("www.youtube.com/") || lower.hasPrefix("youtube.com/") || lower.hasPrefix("youtu.be/")
            || lower.hasPrefix("m.youtube.com/") || lower.hasPrefix("music.youtube.com/") {
            return "https://" + input
        }
        return "ytsearch1:" + input
    }

    public nonisolated static func arguments(input: String, folder: URL, tempFolder: URL, ffmpegFolder: URL) -> [String] {
        [
            "--ignore-config",              // 사용자 설정 파일(로그인 정보가 있을 수 있음)을 읽지 않음
            "--no-cookies",                 // 쿠키 파일을 쓰지 않음
            "--no-cookies-from-browser",    // 브라우저 로그인 정보를 쓰지 않음
            "--no-plugin-dirs",             // 로그인용 플러그인을 읽지 않음
            "--no-cache-dir",               // 캐시에 남은 로그인 토큰을 쓰지 않음
            "--no-playlist",                // 재생목록 주소여도 그 곡 하나만
            "-f", "bestaudio[ext=m4a]/bestaudio",
            "-x", "--audio-format", "m4a",  // 곡 목록이 읽는 m4a 로
            "--embed-metadata",             // 제목·아티스트 넣기
            "--parse-metadata", "title:%(artist)s - %(title)s",  // "가수 - 제목" 꼴이면 나눠 넣기
            "--ffmpeg-location", ffmpegFolder.path,
            "--newline", "--progress",
            "--progress-template", "download:DJJKPROG %(progress._percent_str)s",
            "--print", "before_dl:DJJKTITLE %(title)s",
            "--print", "after_move:DJJKFILE %(filepath)s",
            "-P", folder.path,
            "-P", "temp:" + tempFolder.path,  // 받는 중 파일은 받기별 임시 폴더에
            "-o", "%(title).150B [%(id)s].%(ext)s",
            "--",                           // 이 뒤는 옵션이 아님(검색어가 - 로 시작해도 안전)
            target(for: input),
        ]
    }

    public enum OutputLine: Equatable {
        case title(String), progress(Double), finishing, file(URL), error(String)
    }

    public nonisolated static func parse(line raw: String) -> OutputLine? {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("DJJKTITLE ") { return .title(String(line.dropFirst(10))) }
        if line.hasPrefix("DJJKFILE ") { return .file(URL(fileURLWithPath: String(line.dropFirst(9)))) }
        if line.hasPrefix("DJJKPROG ") {
            let s = line.dropFirst(9).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")
            if let v = Double(s) { return .progress(min(max(v / 100, 0), 1)) }
            return nil
        }
        if line.hasPrefix("[ExtractAudio]") || line.hasPrefix("[Metadata]") || line.hasPrefix("[FixupM4a]") {
            return .finishing
        }
        if line.hasPrefix("ERROR:") { return .error(String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    nonisolated static func friendly(error: String?, status: Int32) -> String {
        guard let e = error else { return "받지 못했어요(도구 종료 코드 \(status))" }
        let l = e.lowercased()
        if l.contains("unable to download") || l.contains("urlopen") || l.contains("getaddrinfo") || l.contains("timed out") {
            return "인터넷 연결을 확인해 주세요 — \(e)"
        }
        if l.contains("sign in") || l.contains("age") && l.contains("confirm") {
            return "로그인이 필요한 영상이라 받을 수 없어요 — \(e)"
        }
        if l.contains("private") || l.contains("unavailable") { return "볼 수 없는 영상이에요 — \(e)" }
        if l.contains("is not a valid url") || l.contains("unsupported url") { return "주소를 확인해 주세요 — \(e)" }
        return e
    }
}

/// 도구 출력 조각을 줄 단위로 나눈다(진행률은 \r 로 끝나기도 함)
private final class LineReader: @unchecked Sendable {
    private var buffer = Data()
    private let lock = NSLock()
    private let onLine: @Sendable (String) -> Void

    init(onLine: @escaping @Sendable (String) -> Void) { self.onLine = onLine }

    func feed(_ data: Data) {
        lock.lock()
        buffer.append(data)
        var lines: [String] = []
        while let idx = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            let chunk = buffer[buffer.startIndex..<idx]
            buffer.removeSubrange(buffer.startIndex...idx)
            if let s = String(data: chunk, encoding: .utf8), !s.isEmpty { lines.append(s) }
        }
        lock.unlock()
        lines.forEach(onLine)
    }

    func flush() {
        lock.lock()
        let rest = buffer
        buffer.removeAll()
        lock.unlock()
        if let s = String(data: rest, encoding: .utf8), !s.isEmpty { onLine(s) }
    }
}
