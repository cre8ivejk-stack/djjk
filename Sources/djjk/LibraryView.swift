import SwiftUI
import DJCore

/// 아래 곡 목록 칸. 탭: 내 음악 / 유튜브 찾기 / 구할 곡 메모
struct LibraryView: View {
    let library: Library
    let mixer: Mixer
    let downloader: YouTubeDownloader
    let wishList: WishList

    enum Tab: String, CaseIterable, Identifiable {
        case mine = "내 음악", youtube = "유튜브 찾기", wishlist = "구할 곡 메모"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .mine
    @State private var search = ""
    @State private var selection: Track.ID?
    @State private var sortOrder = [KeyPathComparator(\Track.title)]
    /// 유튜브 찾기 탭의 입력 칸(구할 곡 메모에서 검색어를 넘겨 받는다)
    @State private var youtubeInput = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("곡 목록").font(.headline)
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 320)
                Spacer()
                if tab == .mine {
                    TextField("검색 (제목·아티스트)", text: $search)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                }
            }

            switch tab {
            case .mine: myMusic
            case .youtube: YouTubeDownloadView(downloader: downloader, library: library, mixer: mixer,
                                               input: $youtubeInput)
            case .wishlist: WishListView(wishList: wishList, onSearchYouTube: searchYouTube)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12)))
        )
    }

    private var myMusic: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                Text("폴더").font(.caption).foregroundStyle(.secondary)
                Text(library.folderURL?.lastPathComponent ?? "고른 폴더 없음")
                    .lineLimit(2)
                if library.downloadsFolderURL != nil {
                    Text("+ 받은 곡 폴더").font(.caption).foregroundStyle(.secondary)
                        .help("유튜브 찾기 탭에서 받은 곡도 함께 보여요")
                }
                Text("\(library.tracks.count)곡" + (library.isScanning ? " · 읽는 중…" : ""))
                    .font(.caption).foregroundStyle(.secondary)
                Button("음악 폴더 고르기…") { chooseFolder() }
                    .controlSize(.small)
                Button(library.isAnalyzingAll ? "분석 멈추기" : "BPM 모두 분석") { library.analyzeAll() }
                    .controlSize(.small)
                    .disabled(library.tracks.isEmpty && !library.isAnalyzingAll)
                    .help("아직 분석하지 않은 곡의 BPM 을 차례로 찾아요. 앱을 끄면 결과는 사라져요(저장은 다음 단계)")
                Divider().padding(.vertical, 4)
                Text("고른 곡 올리기").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    Button("덱 A") { if let t = selectedTrack { load(t, into: mixer.deckA) } }
                        .tint(DeckColor.a)
                    Button("덱 B") { if let t = selectedTrack { load(t, into: mixer.deckB) } }
                        .tint(DeckColor.b)
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .disabled(selectedTrack == nil)
                Spacer()
            }
            .frame(width: 150, alignment: .leading)

            Table(visibleTracks, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("제목", value: \.title)
                TableColumn("아티스트", value: \.artist)
                TableColumn("BPM", value: \.bpmSortKey) { t in
                    Text(t.bpm.map { String(format: "%.2f", $0) } ?? "-")
                        .monospacedDigit()
                        .foregroundStyle(t.bpm == nil ? .secondary : .primary)
                }.width(60)
                TableColumn("키") { _ in Text("-").foregroundStyle(.secondary) }.width(40)
                TableColumn("길이", value: \.durationSortKey) { t in
                    Text(formatTime(t.duration)).monospacedDigit()
                }.width(60)
                TableColumn("분석") { t in analysisText(t.analysis) }.width(60)
            }
            .contextMenu(forSelectionType: Track.ID.self) { ids in
                if let id = ids.first, let track = library.tracks.first(where: { $0.id == id }) {
                    Button("덱 A에 올리기") { load(track, into: mixer.deckA) }
                    Button("덱 B에 올리기") { load(track, into: mixer.deckB) }
                }
            } primaryAction: { ids in
                if let id = ids.first, let track = library.tracks.first(where: { $0.id == id }) {
                    load(track, into: mixer.deckForQuickLoad)
                }
            }
            .overlay {
                if library.tracks.isEmpty && !library.isScanning {
                    Text("[음악 폴더 고르기…]를 눌러 내 음악 폴더를 고르거나, '유튜브 찾기' 탭에서 곡을 받아 주세요.\n곡을 두 번 누르면 쉬고 있는 덱에 올라가요(오른쪽 클릭으로 덱 A·B 고르기).")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var visibleTracks: [Track] {
        let q = search.trimmingCharacters(in: .whitespaces)
        let filtered = q.isEmpty ? library.tracks : library.tracks.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q)
        }
        return filtered.sorted(using: sortOrder)
    }

    /// 구할 곡 메모 → 유튜브 찾기 탭으로 넘어가 그 검색어로 바로 찾는다(받기 도구가 없으면 칸에만 넣음)
    private func searchYouTube(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        youtubeInput = q
        tab = .youtube
        if downloader.tools != nil { downloader.search(q) }
    }

    private var selectedTrack: Track? {
        guard let selection else { return nil }
        return library.tracks.first(where: { $0.id == selection })
    }

    private func load(_ track: Track, into deck: Deck) {
        deck.load(url: track.url, title: track.title, artist: track.artist,
                  knownBeatGrid: library.knownGrid(for: track.url))
    }

    @ViewBuilder
    private func analysisText(_ s: Track.AnalysisState) -> some View {
        switch s {
        case .notYet: Text("대기").foregroundStyle(.secondary)
        case .analyzing: Text("분석 중…").foregroundStyle(.orange)
        case .done: Text("완료").foregroundStyle(.green)
        case .failed: Text("못 찾음").foregroundStyle(.secondary)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "음악 폴더 고르기"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = library.folderURL ?? FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
        if panel.runModal() == .OK, let url = panel.url {
            library.scan(folder: url)
        }
    }
}
