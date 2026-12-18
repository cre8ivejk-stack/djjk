import SwiftUI
import DJCore

/// 아래 곡 목록 칸. 탭: 내 음악 / 유튜브 찾기 / 구할 곡 메모 / 자동 믹스 / 샘플러
struct LibraryView: View {
    let library: Library
    let mixer: Mixer
    let downloader: YouTubeDownloader
    let wishList: WishList

    enum Tab: String, CaseIterable, Identifiable {
        case mine = "내 음악", youtube = "유튜브 찾기", wishlist = "구할 곡 메모", automix = "자동 믹스"
        case sampler = "샘플러"
        var id: String { rawValue }
    }

    /// 자동 믹스(탭을 바꿔도 계속 돈다)
    @State private var autoMix: AutoMix?
    /// 효과음 샘플러(패드 8개, ~/Library/Application Support/djjk/sampler.json)
    @State private var sampler: Sampler?

    @State private var tab: Tab = .mine
    @State private var search = ""
    @State private var selection: Track.ID?
    @State private var sortOrder = [KeyPathComparator(\Track.title)]
    /// 유튜브 찾기 탭의 입력 칸(구할 곡 메모에서 검색어를 넘겨 받는다)
    @State private var youtubeInput = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("곡 목록").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text)
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 480)
                Spacer()
                // 효과음 패드 줄: 어느 탭에서든 바로 누른다(샘플러 탭에서는 큰 패드가 있어 숨김)
                if let sampler, tab != .sampler { SamplerStrip(sampler: sampler) }
                if tab == .mine {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.sub)
                        TextField("검색 (제목·아티스트)", text: $search)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .frame(width: 190)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
                }
            }

            switch tab {
            case .mine: myMusic
            case .youtube: YouTubeDownloadView(downloader: downloader, library: library, mixer: mixer,
                                               input: $youtubeInput)
            case .wishlist: WishListView(wishList: wishList, onSearchYouTube: searchYouTube)
            case .automix:
                if let autoMix { AutoMixView(autoMix: autoMix, library: library, mixer: mixer) }
            case .sampler:
                if let sampler { SamplerView(sampler: sampler) }
            }
        }
        .onAppear {
            if sampler == nil { sampler = Sampler() }
            KeyboardShortcuts.shared.sampler = sampler
            if autoMix == nil {
                let lib = library
                autoMix = AutoMix(mixer: mixer, memory: mixer.deckA.memory) { lib.knownGrid(for: $0) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .djPanel()
    }

    private var myMusic: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text("폴더").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.sub)
                HStack(spacing: 5) {
                    Image(systemName: "folder.fill").font(.system(size: 11)).foregroundStyle(DeckColor.a)
                    Text(library.folderURL?.lastPathComponent ?? "고른 폴더 없음")
                        .font(.system(size: 12, weight: .semibold)).lineLimit(2)
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(DeckColor.a.opacity(0.14)))
                Text((library.downloadsFolderURL != nil ? "+ 받은 곡 폴더 · " : "")
                     + "\(library.tracks.count)곡" + (library.isScanning ? " · 읽는 중…" : ""))
                    .font(.system(size: 11)).foregroundStyle(Theme.sub)
                    .help("유튜브 찾기 탭에서 받은 곡도 함께 보여요")
                Button("음악 폴더 고르기…") { chooseFolder() }
                    .buttonStyle(DJButtonStyle(small: true))
                Button(library.isAnalyzingAll ? "분석 멈추기" : "BPM 모두 분석") { library.analyzeAll() }
                    .buttonStyle(DJButtonStyle(isOn: library.isAnalyzingAll, tint: Theme.warn, small: true))
                    .disabled(library.tracks.isEmpty && !library.isAnalyzingAll)
                    .help("아직 분석하지 않은 곡의 BPM 을 차례로 찾아요. 찾은 값은 저장돼서 앱을 껐다 켜도 남아요")
                Spacer(minLength: 4)
                Text("고른 곡 올리기").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.sub)
                HStack(spacing: 4) {
                    Button("덱 A") { if let t = selectedTrack { load(t, into: mixer.deckA) } }
                        .buttonStyle(DJButtonStyle(isOn: true, tint: DeckColor.a, small: true, minWidth: 54))
                    Button("덱 B") { if let t = selectedTrack { load(t, into: mixer.deckB) } }
                        .buttonStyle(DJButtonStyle(isOn: true, tint: DeckColor.b, small: true, minWidth: 54))
                }
                .disabled(selectedTrack == nil)
            }
            .frame(width: 150, alignment: .leading)

            Table(visibleTracks, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("") { t in deckDot(t) }.width(22)
                TableColumn("제목", value: \.title) { t in
                    Text(t.title).foregroundStyle(Theme.text)
                }
                TableColumn("아티스트", value: \.artist) { t in
                    Text(t.artist).foregroundStyle(Theme.sub)
                }
                TableColumn("BPM", value: \.bpmSortKey) { t in
                    Text(t.bpm.map { String(format: "%.2f", $0) } ?? "–")
                        .font(Theme.mono(12))
                        .foregroundStyle(t.bpm == nil ? Theme.sub : Theme.text)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }.width(64)
                TableColumn("키") { _ in Text("–").foregroundStyle(Theme.sub) }.width(36)
                TableColumn("길이", value: \.durationSortKey) { t in
                    Text(formatTime(t.duration)).font(Theme.mono(12))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }.width(56)
                TableColumn("분석") { t in analysisText(t.analysis) }.width(70)
            }
            .alternatingRowBackgrounds(.enabled)
            .scrollContentBackground(.hidden)
            .background(Theme.well.opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
            .contextMenu(forSelectionType: Track.ID.self) { ids in
                if let id = ids.first, let track = library.tracks.first(where: { $0.id == id }) {
                    Button("덱 A에 올리기") { load(track, into: mixer.deckA) }
                    Button("덱 B에 올리기") { load(track, into: mixer.deckB) }
                    Button("자동 믹스에 담기") { autoMix?.add([AutoMix.Item(track)]) }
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
                        .foregroundStyle(Theme.sub)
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

    /// 지금 덱에 올라간 곡이면 그 덱 색 점
    @ViewBuilder
    private func deckDot(_ t: Track) -> some View {
        let url = t.url.standardizedFileURL
        let onA = mixer.deckA.fileURL?.standardizedFileURL == url
        let onB = mixer.deckB.fileURL?.standardizedFileURL == url
        HStack(spacing: 2) {
            if onA { Circle().fill(DeckColor.a).frame(width: 7, height: 7).help("덱 A에 올라가 있어요") }
            if onB { Circle().fill(DeckColor.b).frame(width: 7, height: 7).help("덱 B에 올라가 있어요") }
        }
    }

    @ViewBuilder
    private func analysisText(_ s: Track.AnalysisState) -> some View {
        switch s {
        case .notYet: pill("대기", Theme.sub, filled: false)
        case .analyzing: pill("분석 중…", Theme.warn)
        case .done: pill("완료", Theme.ok)
        case .failed: pill("못 찾음", Theme.sub, filled: false)
        }
    }

    private func pill(_ text: String, _ color: Color, filled: Bool = true) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 1)
            .background(Capsule().fill(filled ? color.opacity(0.14) : .clear))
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
