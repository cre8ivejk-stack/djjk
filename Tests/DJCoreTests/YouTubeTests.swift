import Foundation
import Testing
@testable import DJCore

@Suite struct YouTubeArgumentTests {
    let folder = URL(fileURLWithPath: "/tmp/받은 곡", isDirectory: true)
    let ff = URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true)
    let temp = URL(fileURLWithPath: "/tmp/받은 곡/.djjk-받는중/x", isDirectory: true)

    @Test func 검색어는_첫_결과로() {
        #expect(YouTubeDownloader.target(for: "Alan Walker Fade") == "ytsearch1:Alan Walker Fade")
        #expect(YouTubeDownloader.target(for: "-rm -rf") == "ytsearch1:-rm -rf")
    }

    @Test func 주소는_그대로() {
        #expect(YouTubeDownloader.target(for: "https://www.youtube.com/watch?v=abc") == "https://www.youtube.com/watch?v=abc")
        #expect(YouTubeDownloader.target(for: "youtu.be/abc") == "https://youtu.be/abc")
    }

    @Test func 로그인_정보를_넘기지_않음() {
        let a = YouTubeDownloader.arguments(input: "https://youtu.be/abc", folder: folder, tempFolder: temp, ffmpegFolder: ff)
        #expect(a.contains("--ignore-config"))
        #expect(a.contains("--no-cookies"))
        #expect(a.contains("--no-cookies-from-browser"))
        #expect(a.contains("--no-plugin-dirs"))
        #expect(a.contains("--no-cache-dir"))
        #expect(!a.contains("--cookies"))
        #expect(!a.contains("--cookies-from-browser"))
        #expect(!a.contains("--username") && !a.contains("--password") && !a.contains("--netrc"))
    }

    @Test func 받기_설정() {
        let a = YouTubeDownloader.arguments(input: "-x 위험한 검색어", folder: folder, tempFolder: temp, ffmpegFolder: ff)
        #expect(a.contains("temp:" + temp.path))
        // 입력은 늘 맨 끝, 그 앞에 "--" 가 있어 옵션으로 읽히지 않음
        #expect(a.last == "ytsearch1:-x 위험한 검색어")
        #expect(a[a.count - 2] == "--")
        #expect(a.contains("--no-playlist"))
        #expect(a.contains("--embed-metadata"))
        if let i = a.firstIndex(of: "--audio-format") { #expect(a[i + 1] == "m4a") } else { Issue.record("m4a 없음") }
        if let i = a.firstIndex(of: "-P") { #expect(a[i + 1] == folder.path) } else { Issue.record("폴더 없음") }
    }

    @Test func 출력_읽기() {
        #expect(YouTubeDownloader.parse(line: "DJJKTITLE Alan Walker - Fade") == .title("Alan Walker - Fade"))
        #expect(YouTubeDownloader.parse(line: "DJJKPROG  42.5%") == .progress(0.425))
        #expect(YouTubeDownloader.parse(line: "DJJKPROG 100.0%") == .progress(1))
        #expect(YouTubeDownloader.parse(line: "DJJKPROG   N/A") == nil)
        #expect(YouTubeDownloader.parse(line: "[ExtractAudio] Not converting audio") == .finishing)
        #expect(YouTubeDownloader.parse(line: "DJJKFILE /a/b c.m4a") == .file(URL(fileURLWithPath: "/a/b c.m4a")))
        #expect(YouTubeDownloader.parse(line: "ERROR: [youtube] x: Video unavailable") == .error("[youtube] x: Video unavailable"))
        #expect(YouTubeDownloader.parse(line: "[youtube] Extracting URL") == nil)
    }

    @Test func 곡_파일_종류() {
        #expect(Library.isAudioFile(URL(fileURLWithPath: "/a/x.m4a")))
        #expect(!Library.isAudioFile(URL(fileURLWithPath: "/a/x.m4a.part")))
        #expect(!Library.isAudioFile(URL(fileURLWithPath: "/a/x.webm")))
    }

    @Test func 도구에_넘기는_환경_값은_필요한_것만() {
        let env = YouTubeDownloader.environment(tools: .init(ytdlp: URL(fileURLWithPath: "/x/yt-dlp"), ffmpegFolder: ff))
        #expect(Set(env.keys).isSubset(of: ["PATH", "LANG", "LC_ALL", "PYTHONIOENCODING", "PYTHONUNBUFFERED", "HOME", "TMPDIR", "USER"]))
        #expect(env["PYTHONIOENCODING"] == "utf-8")
        #expect(env["PATH"]?.hasPrefix(ff.path) == true)
    }
}

@MainActor
@Suite struct DownloadsFolderTests {
    /// 받은 곡 폴더에 파일이 생기면 곡 목록에 저절로 들어가고, 지우면 빠진다
    @Test func 폴더를_지켜보다_새_곡_넣기() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("djjk-dl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = Library()
        lib.setDownloadsFolder(dir)
        #expect(FileManager.default.fileExists(atPath: dir.path))
        try await waitUntil { !lib.isScanning }
        #expect(lib.tracks.isEmpty)

        let src = try makeBeatFile(bpm: 120, firstBeat: 0.1, seconds: 3)
        let dst = dir.appendingPathComponent("새 곡.wav")
        // 받는 중 파일(숨김 임시 폴더 안)은 곡으로 넣지 않는다
        let temp = dir.appendingPathComponent(YouTubeDownloader.tempFolderName).appendingPathComponent("job")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: src, to: temp.appendingPathComponent("새 곡.wav"))
        try await Task.sleep(for: .milliseconds(900))
        #expect(lib.tracks.isEmpty)
        try FileManager.default.moveItem(at: temp.appendingPathComponent("새 곡.wav"), to: dst)
        try await waitUntil { lib.tracks.count == 1 }
        #expect(lib.tracks.first?.url.lastPathComponent == "새 곡.wav")
        try await waitUntil { lib.tracks.first?.duration != nil }
        #expect(abs((lib.tracks.first?.duration ?? 0) - 3) < 0.1)

        try FileManager.default.removeItem(at: dst)
        try await waitUntil { lib.tracks.isEmpty }
    }

    @Test func 음악_폴더와_받은_곡_폴더를_함께_보임() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("djjk-both-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let music = root.appendingPathComponent("music"), dl = root.appendingPathComponent("dl")
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        let src = try makeBeatFile(bpm: 120, firstBeat: 0.1, seconds: 2)
        try FileManager.default.copyItem(at: src, to: music.appendingPathComponent("a.wav"))
        let lib = Library()
        lib.setDownloadsFolder(dl)
        try FileManager.default.copyItem(at: src, to: dl.appendingPathComponent("b.wav"))
        lib.scan(folder: music)
        try await waitUntil { !lib.isScanning && lib.tracks.count == 2 }
        #expect(Set(lib.tracks.map(\.url.lastPathComponent)) == ["a.wav", "b.wav"])
        UserDefaults.standard.removeObject(forKey: "musicFolderPath")
    }
}

/// 진짜 yt-dlp 대신 흉내 내는 스크립트로 끝 처리 순서·취소·동시 받기·실패 표시를 본다.
/// 검색어로 동작을 고른다: fast(바로 끝남) / slow(오래 걸림) / bad(실패)
@MainActor
@Suite struct FakeToolTests {
    let root: URL
    let tools: YouTubeDownloader.Tools

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("djjk-fake-\(UUID().uuidString)")
        let bin = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let src = try makeBeatFile(bpm: 120, firstBeat: 0.1, seconds: 2)
        let script = """
        #!/bin/bash
        home=""; temp=""; prev=""; last=""
        for a in "$@"; do
          if [ "$prev" = "-P" ]; then case "$a" in temp:*) temp="${a#temp:}";; *) home="$a";; esac; fi
          prev="$a"; last="$a"
        done
        mkdir -p "$temp"
        name="${last#ytsearch1:}"
        echo "DJJKTITLE 가짜 $name"
        case "$name" in
          bad*) echo "ERROR: [youtube] x: Video unavailable" >&2; exit 1;;
          slow*) echo "DJJKPROG  10.0%"; cp "\(src.path)" "$temp/$name.wav.part"; exec sleep 30;;
          *) echo "DJJKPROG  50.0%"; echo "DJJKPROG 100.0%"; cp "\(src.path)" "$temp/$name.wav"
             mv "$temp/$name.wav" "$home/$name.wav"; echo "DJJKFILE $home/$name.wav"; exit 0;;
        esac
        """
        let y = bin.appendingPathComponent("yt-dlp")
        try script.write(to: y, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: y.path)
        tools = .init(ytdlp: y, ffmpegFolder: bin)
    }

    func finished(_ dl: YouTubeDownloader, _ id: UUID) async throws -> YouTubeDownloader.Job {
        try await waitUntil(seconds: 10) { dl.jobs.first { $0.id == id }?.isRunning == false }
        // 끝 처리 뒤 임시 폴더 정리까지
        try await Task.sleep(for: .milliseconds(100))
        return try #require(dl.jobs.first { $0.id == id })
    }

    @Test func 바로_끝나도_파일을_놓치지_않음() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("받은 곡")
        let dl = YouTubeDownloader(folder: folder, tools: tools)
        var got: [URL] = []
        dl.onFinished = { got.append($0) }
        // 여러 번 되풀이해 끝 처리가 마지막 줄보다 먼저 오는 경우가 없는지
        for n in 0..<15 {
            let id = try #require(dl.start("fast\(n)"))
            let job = try await finished(dl, id)
            #expect(job.state == .done, "\(n)번째: \(job.state)")
            #expect(job.title == "가짜 fast\(n)")
        }
        #expect(got.count == 15)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(YouTubeDownloader.tempFolderName).path))
    }

    @Test func 취소하면_그_받기의_임시_파일만_지움() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("받은 곡")
        let dl = YouTubeDownloader(folder: folder, tools: tools)
        let slow = try #require(dl.start("slow1"))
        let slow2 = try #require(dl.start("slow2"))
        try await waitUntil { dl.jobs.allSatisfy { if case .downloading = $0.state { true } else { false } } }
        let t1 = try #require(dl.jobs.first { $0.id == slow }?.tempFolder)
        let t2 = try #require(dl.jobs.first { $0.id == slow2 }?.tempFolder)
        try await waitUntil { FileManager.default.fileExists(atPath: t1.appendingPathComponent("slow1.wav.part").path) }
        #expect(dl.isBusy)

        dl.cancel(slow)
        let job = try await finished(dl, slow)
        #expect(job.state == .cancelled)
        #expect(!FileManager.default.fileExists(atPath: t1.path))
        // 다른 받기의 임시 파일은 그대로
        #expect(FileManager.default.fileExists(atPath: t2.appendingPathComponent("slow2.wav.part").path))
        #expect(dl.jobs.first { $0.id == slow2 }?.isRunning == true)

        // 같이 받던 다른 곡은 잘 끝남
        let fast = try #require(dl.start("fast"))
        #expect(try await finished(dl, fast).state == .done)

        dl.cancelAll()
        #expect(!FileManager.default.fileExists(atPath: t2.path))
        #expect(!dl.isBusy)
        dl.clearFinished()
        #expect(dl.jobs.isEmpty)
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(left == ["fast.wav"], "남은 파일: \(left)")
    }

    @Test func 실패는_알아듣게_표시() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let dl = YouTubeDownloader(folder: root.appendingPathComponent("받은 곡"), tools: tools)
        let id = try #require(dl.start("bad"))
        let job = try await finished(dl, id)
        guard case .failed(let msg) = job.state else { Issue.record("실패가 아님: \(job.state)"); return }
        #expect(msg.contains("볼 수 없는 영상"))
    }
}

/// 인터넷으로 실제 한 곡을 받아 본다. DJJK_NET_TEST=1 일 때만 돈다(무료 배포곡 NCS).
@MainActor
@Suite struct RealDownloadTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DJJK_NET_TEST"] == "1"))
    func 실제로_한_곡_받기() async throws {
        let tools = try #require(YouTubeDownloader.findTools())
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../build/yt-app-test").standardizedFileURL
        try? FileManager.default.removeItem(at: dir)
        let lib = Library()
        let dl = YouTubeDownloader(folder: dir, tools: tools)
        dl.onFinished = { lib.addFile($0) }
        lib.setDownloadsFolder(dir)

        var sawProgress = false
        let id = try #require(dl.start("NoCopyrightSounds Alan Walker Fade"))
        let deadline = Date().addingTimeInterval(180)
        while Date() < deadline {
            let job = try #require(dl.jobs.first { $0.id == id })
            if case .downloading = job.state { sawProgress = true }
            if !job.isRunning { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let job = try #require(dl.jobs.first { $0.id == id })
        #expect(job.state == .done, "상태: \(job.state)")
        #expect(sawProgress)
        let url = try #require(job.fileURL)
        #expect(url.pathExtension == "m4a")
        // 받은 곡 폴더에는 다 된 곡 하나만 남고 임시 폴더는 없어짐
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == [url.lastPathComponent])
        try await waitUntil(seconds: 10) { lib.tracks.contains { $0.url.standardizedFileURL == url.standardizedFileURL && $0.duration != nil } }
        let t = try #require(lib.tracks.first { $0.url.standardizedFileURL == url.standardizedFileURL })
        print("받은 곡:", url.lastPathComponent, "| 제목:", t.title, "| 아티스트:", t.artist, "| 길이:", formatTime(t.duration))
        #expect(!t.artist.isEmpty)
        #expect((t.duration ?? 0) > 60)

        // 덱에 올려 파형·BPM 까지 되는지
        let deck = Deck(name: "시험")
        deck.load(url: t.url, title: t.title, artist: t.artist)
        try await waitUntil(seconds: 30) { deck.beatGrid != nil }
        print("BPM:", deck.beatGrid?.bpm ?? 0)
        #expect(deck.duration > 60)
    }
}

@MainActor
func waitUntil(seconds: Double = 5, _ cond: () -> Bool) async throws {
    let end = Date().addingTimeInterval(seconds)
    while !cond() {
        if Date() > end { Issue.record("시간 안에 조건이 맞지 않음"); return }
        try await Task.sleep(for: .milliseconds(50))
    }
}
