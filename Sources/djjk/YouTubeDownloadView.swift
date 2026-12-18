import SwiftUI
import AppKit
import DJCore

/// 곡 목록의 '유튜브 찾기' 탭: 주소나 검색어를 넣고 [받기] → 받은 곡 폴더에 저장 → 곡 목록에 바로 들어감
struct YouTubeDownloadView: View {
    let downloader: YouTubeDownloader
    let library: Library
    let mixer: Mixer

    @State private var input = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField("유튜브 주소나 검색어 (검색어면 첫 번째 결과를 받아요)", text: $input)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(startDownload)
                Button("받기", action: startDownload)
                    .buttonStyle(.borderedProminent)
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || downloader.tools == nil)
            }

            HStack(spacing: 6) {
                Text("받은 곡 폴더:").foregroundStyle(.secondary)
                Text(downloader.folderURL.path(percentEncoded: false))
                    .lineLimit(1).truncationMode(.middle)
                    .help(downloader.folderURL.path(percentEncoded: false))
                Button("Finder에서 보기") {
                    downloader.ensureFolder()
                    NSWorkspace.shared.open(downloader.folderURL)
                }
                Button("폴더 바꾸기…", action: chooseFolder)
                    .disabled(downloader.isBusy)
                    .help(downloader.isBusy ? "받는 중에는 폴더를 바꿀 수 없어요" : "받은 곡을 둘 폴더를 골라요")
                Spacer()
                if downloader.jobs.contains(where: { !$0.isRunning }) {
                    Button("끝난 항목 지우기") { downloader.clearFinished() }
                        .help("목록에서만 지워요. 받은 파일은 그대로 있어요")
                }
            }
            .font(.caption)
            .controlSize(.small)

            if downloader.tools == nil {
                HStack {
                    Text("받기 도구가 설치돼 있지 않아요. 터미널에서 brew install yt-dlp ffmpeg 를 실행한 뒤 [다시 확인]을 눌러 주세요.")
                        .foregroundStyle(.orange)
                    Button("다시 확인") { downloader.refreshTools() }.controlSize(.small)
                }
                .font(.caption)
            }

            List(downloader.jobs) { job in
                JobRow(job: job, downloader: downloader, library: library, mixer: mixer)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .overlay {
                if downloader.jobs.isEmpty {
                    Text("받은 곡은 '내 음악' 탭 곡 목록에 바로 들어가요.\n다 받으면 여기서 [덱 A]·[덱 B]로 바로 올릴 수도 있어요.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
            }

            Text("개인 연습용으로만 쓰세요. 받은 곡을 공연·배포에 쓰지 말고, 오래 쓸 곡은 정식으로 구매해 주세요. 유튜브 로그인 정보는 쓰지 않아요.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func startDownload() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, downloader.tools != nil else { return }
        if downloader.start(text) != nil { input = "" }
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

private struct JobRow: View {
    let job: YouTubeDownloader.Job
    let downloader: YouTubeDownloader
    let library: Library
    let mixer: Mixer

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(job.title ?? job.input).lineLimit(1)
                statusLine
            }
            Spacer()
            if job.isRunning {
                Button("취소") { downloader.cancel(job.id) }.controlSize(.small)
            } else if job.state == .done, let url = job.fileURL {
                HStack(spacing: 4) {
                    Button("덱 A") { load(url, into: mixer.deckA) }.tint(DeckColor.a)
                    Button("덱 B") { load(url, into: mixer.deckB) }.tint(DeckColor.b)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var statusLine: some View {
        switch job.state {
        case .starting:
            HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("곡 찾는 중…") }
                .font(.caption).foregroundStyle(.secondary)
        case .downloading(let v):
            HStack(spacing: 6) {
                ProgressView(value: v).frame(width: 160)
                Text("받는 중 \(Int((v * 100).rounded()))%").monospacedDigit()
            }
            .font(.caption).foregroundStyle(.secondary)
        case .finishing:
            HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("소리 파일로 바꾸고 곡 정보 넣는 중…") }
                .font(.caption).foregroundStyle(.secondary)
        case .done:
            Text("다 받았어요 · 곡 목록에 들어갔어요").font(.caption).foregroundStyle(.green)
        case .failed(let msg):
            Text("못 받았어요: \(msg)").font(.caption).foregroundStyle(.red).lineLimit(2).help(msg)
        case .cancelled:
            Text("취소했어요").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func load(_ url: URL, into deck: Deck) {
        let track = library.tracks.first { $0.url.standardizedFileURL == url.standardizedFileURL }
        let key = track?.url ?? url
        deck.load(url: key, title: track?.title ?? job.title ?? url.deletingPathExtension().lastPathComponent,
                  artist: track?.artist ?? "", knownBeatGrid: library.beatGrids[key])
    }
}
