import SwiftUI
import AppKit
import DJCore

/// 곡 목록의 '유튜브 찾기' 탭: 주소나 검색어를 넣고 [받기] → 받은 곡 폴더에 저장 → 곡 목록에 바로 들어감
struct YouTubeDownloadView: View {
    let downloader: YouTubeDownloader
    let library: Library
    let mixer: Mixer

    /// 입력 칸(곡 목록이 들고 있어 구할 곡 메모에서 검색어를 넣어 줄 수 있다)
    @Binding var input: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.sub)
                    TextField("검색어를 넣으면 결과 목록에서 골라 받고, 유튜브 주소를 넣으면 바로 받아요", text: $input)
                        .textFieldStyle(.plain)
                        .onSubmit(submit)
                }
                .djField()
                Button(isAddress ? "받기" : "찾기", action: submit)
                    .buttonStyle(DJButtonStyle(isOn: true, tint: Theme.text, minWidth: 54))
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || downloader.tools == nil)
            }

            HStack(spacing: 6) {
                Text("받은 곡 폴더").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.sub)
                Text(Self.shortPath(downloader.folderURL))
                    .font(.system(size: 11)).foregroundStyle(Theme.text)
                    .lineLimit(1).truncationMode(.middle)
                    .help(downloader.folderURL.path(percentEncoded: false))
                Button("Finder에서 보기") {
                    downloader.ensureFolder()
                    NSWorkspace.shared.open(downloader.folderURL)
                }
                .buttonStyle(DJButtonStyle(small: true))
                Button("폴더 바꾸기…", action: chooseFolder)
                    .buttonStyle(DJButtonStyle(small: true))
                    .disabled(downloader.isBusy)
                    .help(downloader.isBusy ? "받는 중에는 폴더를 바꿀 수 없어요" : "받은 곡을 둘 폴더를 골라요")
                Spacer()
                if downloader.jobs.contains(where: { !$0.isRunning }) {
                    Button("끝난 항목 지우기") { downloader.clearFinished() }
                        .buttonStyle(DJButtonStyle(small: true))
                        .help("목록에서만 지워요. 받은 파일은 그대로 있어요")
                }
            }

            if downloader.tools == nil {
                ToolsSetupGuide(downloader: downloader)
            }

            List {
                searchSection
                if !downloader.jobs.isEmpty {
                    Section("받기") {
                        ForEach(downloader.jobs) { job in
                            JobRow(job: job, downloader: downloader, library: library, mixer: mixer)
                        }
                    }
                }
            }
            .djListWell()
            .overlay {
                if downloader.jobs.isEmpty && downloader.searchState == .idle && downloader.tools != nil {
                    Text("검색어를 넣고 [찾기]를 누르면 결과가 여기 떠요. 마음에 드는 곡의 [받기]를 누르세요.\n다 받으면 그 줄에서 [덱 A]·[덱 B]로 바로 올릴 수 있고, '내 음악' 탭에도 '새로' 표시와 함께 들어가요.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.sub)
                }
            }

            Text("개인 연습용으로만 쓰세요. 받은 곡을 공연·배포에 쓰지 말고, 오래 쓸 곡은 정식으로 구매해 주세요. 유튜브 로그인 정보는 쓰지 않아요.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.sub)
        }
    }

    private var isAddress: Bool { YouTubeDownloader.isAddress(input) }

    /// 집 폴더는 ~ 로 줄여 보인다("~/Music/djjk 받은 곡")
    static func shortPath(_ url: URL) -> String {
        let p = url.path(percentEncoded: false)
        let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        let h = home.hasSuffix("/") ? String(home.dropLast()) : home
        if p == h { return "~" }
        if p.hasPrefix(h + "/") { return "~" + p.dropFirst(h.count) }
        return p
    }

    /// 주소면 바로 받고, 검색어면 결과 목록을 띄운다(검색어는 칸에 남겨 둠)
    private func submit() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, downloader.tools != nil else { return }
        if YouTubeDownloader.isAddress(text) {
            if downloader.start(text) != nil { input = "" }
        } else {
            downloader.search(text)
        }
    }

    @ViewBuilder
    private var searchSection: some View {
        switch downloader.searchState {
        case .idle:
            EmptyView()
        case .searching(let q):
            Section {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("'\(q)' 찾는 중…").foregroundStyle(Theme.sub)
                    Spacer()
                    Button("취소") { downloader.cancelSearch() }.buttonStyle(DJButtonStyle(small: true))
                }
                .font(.system(size: 11))
            }
        case .failed(let q, let msg):
            Section {
                HStack {
                    Text("'\(q)' 찾지 못했어요: \(YouTubeDownloader.headline(of: msg))").font(.system(size: 11)).foregroundStyle(Theme.danger)
                        .lineLimit(2).help(msg)
                    Spacer()
                    Button("닫기") { downloader.cancelSearch() }.buttonStyle(DJButtonStyle(small: true))
                }
            }
        case .results(let q, let results):
            Section {
                if results.isEmpty {
                    Text("결과가 없어요. 다른 검색어로 찾아 보세요.").font(.system(size: 11)).foregroundStyle(Theme.sub)
                }
                ForEach(results) { r in
                    SearchResultRow(result: r, downloader: downloader, library: library, mixer: mixer)
                }
            } header: {
                HStack {
                    Text("'\(q)' 검색 결과 \(results.count)개 — 받을 곡의 [받기]를 누르세요")
                        .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.sub)
                    Spacer()
                    Button("결과 닫기") { downloader.cancelSearch() }
                        .buttonStyle(DJButtonStyle(small: true))
                }
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "받은 곡 폴더 고르기"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = downloader.folderURL.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url {
            downloader.setFolder(url)
            library.setDownloadsFolder(url)
        }
    }
}

/// 검색 결과 한 줄: 썸네일 · 제목 · 채널 · 길이 · [받기]
private struct SearchResultRow: View {
    let result: YouTubeDownloader.SearchResult
    let downloader: YouTubeDownloader
    let library: Library
    let mixer: Mixer

    var body: some View {
        HStack(spacing: 8) {
            AsyncImage(url: result.thumbnailURL) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Theme.panelTop
            }
            .frame(width: 80, height: 45)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.border))

            VStack(alignment: .leading, spacing: 2) {
                Text(result.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.text)
                    .lineLimit(1).help(result.title)
                HStack(spacing: 6) {
                    if let ch = result.channel { Text(ch).lineLimit(1) }
                    if let d = result.duration { Text("· " + formatTime(d)).font(Theme.mono(11)) }
                    if let v = result.viewCount { Text("· 조회 " + Self.views(v)) }
                }
                .font(.system(size: 11)).foregroundStyle(Theme.sub)
            }
            Spacer()
            action
        }
        .padding(.vertical, 1)
    }

    @ViewBuilder
    private var action: some View {
        if let job = downloader.job(forVideo: result.id) {
            if job.state == .done, let url = job.fileURL {
                // 다 받으면 이 줄에서 바로 덱에 올린다(아래 '받기' 칸까지 내려가지 않게)
                HStack(spacing: 4) {
                    Text("받았어요").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ok)
                    Button("덱 A") { loadDownloaded(url, title: job.title, into: mixer.deckA, library: library) }
                        .buttonStyle(DJButtonStyle(isOn: true, tint: DeckColor.a, small: true, minWidth: 48))
                    Button("덱 B") { loadDownloaded(url, title: job.title, into: mixer.deckB, library: library) }
                        .buttonStyle(DJButtonStyle(isOn: true, tint: DeckColor.b, small: true, minWidth: 48))
                }
            } else if job.isRunning {
                Text("받는 중…").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.sub)
            } else {
                Text("받았어요").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ok)
            }
        } else {
            Button("받기") { downloader.start(result) }
                .buttonStyle(DJButtonStyle(isOn: true, tint: Theme.text, small: true, minWidth: 48))
                .disabled(downloader.tools == nil)
        }
    }

    static func views(_ n: Int) -> String {
        switch n {
        case 100_000_000...: return String(format: "%.1f억회", Double(n) / 100_000_000)
        case 10_000...: return "\(n / 10_000)만회"
        default: return "\(n)회"
        }
    }
}

private struct JobRow: View {
    let job: YouTubeDownloader.Job
    let downloader: YouTubeDownloader
    let library: Library
    let mixer: Mixer

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(job.title ?? job.input).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.text)
                    .lineLimit(1)
                statusLine
            }
            Spacer()
            if job.isRunning {
                Button("취소") { downloader.cancel(job.id) }.buttonStyle(DJButtonStyle(small: true))
            } else if job.state == .done, let url = job.fileURL {
                HStack(spacing: 4) {
                    Button("덱 A") { loadDownloaded(url, title: job.title, into: mixer.deckA, library: library) }
                        .buttonStyle(DJButtonStyle(isOn: true, tint: DeckColor.a, small: true, minWidth: 48))
                    Button("덱 B") { loadDownloaded(url, title: job.title, into: mixer.deckB, library: library) }
                        .buttonStyle(DJButtonStyle(isOn: true, tint: DeckColor.b, small: true, minWidth: 48))
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var statusLine: some View {
        switch job.state {
        case .starting:
            HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("곡 찾는 중…") }
                .font(.system(size: 11)).foregroundStyle(Theme.sub)
        case .downloading(let v):
            HStack(spacing: 6) {
                ProgressView(value: v).tint(Theme.ok).frame(width: 160)
                Text("받는 중 \(Int((v * 100).rounded()))%").font(Theme.mono(11))
            }
            .font(.system(size: 11)).foregroundStyle(Theme.sub)
        case .finishing:
            HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("소리 파일로 바꾸고 곡 정보 넣는 중…") }
                .font(.system(size: 11)).foregroundStyle(Theme.sub)
        case .done:
            Text("다 받았어요 · '내 음악' 탭에 들어갔어요").font(.system(size: 11)).foregroundStyle(Theme.ok)
        case .failed(let msg):
            Text("못 받았어요: \(YouTubeDownloader.headline(of: msg))").font(.system(size: 11)).foregroundStyle(Theme.danger).lineLimit(2).help(msg)
        case .cancelled:
            Text("취소했어요").font(.system(size: 11)).foregroundStyle(Theme.sub)
        }
    }

}

/// 받은 곡을 덱에 올린다(곡 목록에 이미 들어갔으면 그 제목·아티스트·BPM 을 쓴다)
@MainActor
private func loadDownloaded(_ url: URL, title: String?, into deck: Deck, library: Library) {
    let track = library.tracks.first { $0.url.standardizedFileURL == url.standardizedFileURL }
    let key = track?.url ?? url
    deck.load(url: key, title: track?.title ?? title ?? url.deletingPathExtension().lastPathComponent,
              artist: track?.artist ?? "", knownBeatGrid: library.knownGrid(for: key))
}

/// 받기 도구(yt-dlp·ffmpeg)가 없을 때: 터미널 열기 → [명령 복사] 붙여 넣기 → [다시 확인] 3단계
private struct ToolsSetupGuide: View {
    let downloader: YouTubeDownloader
    @State private var copied: String?

    static let installCommand = "brew install yt-dlp ffmpeg"
    /// 홈브루 공식 설치 명령(https://brew.sh)
    static let brewCommand = #"/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)""#

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("유튜브에서 곡을 받으려면 받기 도구(yt-dlp·ffmpeg)를 한 번 설치해야 해요. 3단계면 돼요.")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.warn)
            HStack(spacing: 6) {
                step("1", "'터미널' 앱을 열어요")
                Button("터미널 열기") { openTerminal() }.buttonStyle(DJButtonStyle(small: true))
            }
            HStack(spacing: 6) {
                step("2", "명령을 복사해 터미널에 붙여 넣고(⌘V) Enter 를 눌러요. 몇 분 걸려요")
                Button(copied == Self.installCommand ? "복사했어요" : "명령 복사") { copy(Self.installCommand) }
                    .buttonStyle(DJButtonStyle(isOn: true, tint: Theme.text, small: true))
                    .help(Self.installCommand)
            }
            HStack(spacing: 6) {
                step("3", "설치가 끝나면 눌러요")
                Button("다시 확인") { downloader.refreshTools() }.buttonStyle(DJButtonStyle(small: true))
            }
            HStack(spacing: 6) {
                Text("터미널에 'command not found: brew'가 나오면 홈브루(맥용 설치 도구)를 먼저 설치해요. 이 명령을 붙여 넣고 안내대로 맥 암호를 넣은 뒤 2단계를 다시 해요.")
                    .font(.system(size: 11)).foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
                Button(copied == Self.brewCommand ? "복사했어요" : "홈브루 설치 명령 복사") { copy(Self.brewCommand) }
                    .buttonStyle(DJButtonStyle(small: true))
                    .help(Self.brewCommand)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.warn.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.warn.opacity(0.35)))
    }

    private func step(_ n: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Text(n).font(Theme.mono(11, .bold)).foregroundStyle(Theme.background)
                .frame(width: 18, height: 18).background(Circle().fill(Theme.warn))
            Text(text).font(.system(size: 12)).foregroundStyle(Theme.text)
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = text
    }

    private func openTerminal() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
