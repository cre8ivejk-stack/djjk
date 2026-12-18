import SwiftUI
import DJCore

/// 아래 곡 목록 칸. 탭: 내 음악 / 유튜브 찾기 / 구할 곡 메모 / 자동 믹스 / 샘플러
/// 탭은 맥 기본 탭 묶음(분할 단추) 그대로 둔다 — ⌘1~⌘5 단축키가 창 안의 이 탭 묶음("내 음악"이 든 것)을 찾아 누른다.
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
    /// 여러 곡을 함께 고를 수 있다(⇧·⌘ 누르고 클릭) — 자동 믹스에 한 번에 담기
    @State private var selection = Set<Track.ID>()
    @State private var sortOrder = [KeyPathComparator(\Track.title)]
    /// 유튜브 찾기 탭의 입력 칸(구할 곡 메모에서 검색어를 넘겨 받는다)
    @State private var youtubeInput = ""
    /// 구할 곡 메모에서 넘긴 검색(이 검색 결과에서 받으면 그 메모를 '구했어요'로)
    @State private var wishSearch: (query: String, id: WishItem.ID)?
    /// 이미 본 받기(메모와 이을지 한 번만 따진다)
    @State private var seenJobs = Set<UUID>()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                if let autoMix, autoMix.isOn, tab != .automix {
                    Button { tab = .automix } label: {
                        HStack(spacing: 5) {
                            Circle().fill(Theme.ok).frame(width: 7, height: 7)
                            Text("자동 믹스 켜짐")
                        }
                    }
                    .buttonStyle(DJButtonStyle(small: true))
                    .help("자동 믹스가 돌고 있어요. 누르면 '자동 믹스' 탭으로 가요")
                }
                Spacer(minLength: 6)
                // 효과음 패드 줄: 어느 탭에서든 바로 누른다(샘플러 탭에서는 큰 패드가 있어 숨김)
                if let sampler, tab != .sampler { SamplerStrip(sampler: sampler) }
                if tab == .mine {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.sub)
                        TextField("검색 (제목·아티스트)", text: $search)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                        if !search.isEmpty {
                            Button { search = "" } label: {
                                Image(systemName: "xmark.circle.fill").font(.system(size: 11))
                            }
                            .buttonStyle(.plain).foregroundStyle(Theme.sub)
                            .help("검색 지우기")
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .frame(minWidth: 120, maxWidth: 190)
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
        // 메모에서 찾은 결과로 받기를 시작하면 그 메모와 잇고, 다 받으면 '구했어요'로
        .onChange(of: downloader.jobs.map(\.id)) { linkWishDownloads() }
        .onChange(of: doneVideoIDs) { _, ids in
            for id in ids { wishList.downloadFinished(videoID: id) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .djPanel()
    }

    // MARK: 내 음악

    private var myMusic: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text("음악 폴더").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.sub)
                HStack(spacing: 5) {
                    Image(systemName: "folder.fill").font(.system(size: 11)).foregroundStyle(Theme.sub)
                    if let folder = library.folderURL {
                        Text(folder.lastPathComponent)
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                            .help(folder.path(percentEncoded: false))
                    } else {
                        Text("아직 안 골랐어요")
                            .font(.system(size: 11)).foregroundStyle(Theme.sub).lineLimit(2)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
                Text(countLine)
                    .font(.system(size: 11)).foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
                    .help("'받은 곡'은 유튜브 찾기 탭에서 받은 곡이에요. 음악 폴더 곡과 함께 보여요")
                HStack(spacing: 4) {
                    Button("폴더 고르기…") { chooseFolder() }
                        .buttonStyle(DJButtonStyle(small: true))
                    Button {
                        library.rescan()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(DJButtonStyle(small: true))
                    .disabled(library.isScanning || (library.folderURL == nil && library.downloadsFolderURL == nil))
                    .help("새로 읽기: Finder 로 음악 폴더에 곡을 넣었으면 눌러 주세요")
                }
                Button(analyzeTitle) { library.analyzeAll() }
                    .buttonStyle(DJButtonStyle(isOn: library.isAnalyzingAll, tint: Theme.warn, small: true))
                    .disabled(library.tracks.isEmpty && !library.isAnalyzingAll)
                    .help("아직 분석하지 않은 곡의 BPM 을 차례로 찾아요. 찾은 값은 저장돼서 앱을 껐다 켜도 남아요")
                Spacer(minLength: 4)
                Text("고른 곡").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.sub)
                HStack(spacing: 4) {
                    Button("덱 A") { if let t = selectedTrack { load(t, into: mixer.deckA) } }
                        .buttonStyle(DJButtonStyle(isOn: true, tint: DeckColor.a, small: true, minWidth: 54))
                    Button("덱 B") { if let t = selectedTrack { load(t, into: mixer.deckB) } }
                        .buttonStyle(DJButtonStyle(isOn: true, tint: DeckColor.b, small: true, minWidth: 54))
                }
                .disabled(selectedTrack == nil)
                .help(selection.count > 1 ? "덱에는 한 곡만 올릴 수 있어요. 한 곡만 골라 주세요" : "고른 곡을 그 덱에 올려요")
                Button(selection.count > 1 ? "자동 믹스에 담기 (\(selection.count)곡)" : "자동 믹스에 담기") {
                    addSelectionToAutoMix(selection)
                }
                .buttonStyle(DJButtonStyle(small: true))
                .disabled(selection.isEmpty)
                .help("고른 곡을 자동 믹스 대기열 끝에 담아요. ⇧·⌘ 를 누른 채 클릭하면 여러 곡을 고를 수 있어요")
            }
            .frame(width: 160, alignment: .leading)

            VStack(alignment: .leading, spacing: 4) {
                Table(of: Track.self, selection: $selection, sortOrder: $sortOrder) {
                    TableColumn("") { t in deckDot(t) }.width(22)
                    TableColumn("제목", value: \.title) { t in
                        HStack(spacing: 5) {
                            if t.isNew() { newBadge }
                            Text(t.title).foregroundStyle(Theme.text).lineLimit(1)
                        }
                        .help(t.title)
                    }
                    TableColumn("아티스트", value: \.artist) { t in
                        Text(t.artist).foregroundStyle(Theme.sub).lineLimit(1).help(t.artist)
                    }
                    TableColumn("BPM", value: \.bpmSortKey) { t in bpmCell(t) }.width(74)
                    TableColumn("길이", value: \.durationSortKey) { t in
                        Text(formatTime(t.duration)).font(Theme.mono(12))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }.width(52)
                    TableColumn("더한 날", value: \.addedSortKey) { t in
                        Text(Self.addedText(t.added)).font(.system(size: 11)).foregroundStyle(Theme.sub)
                    }.width(72)
                } rows: {
                    ForEach(visibleTracks) { t in
                        // 줄을 덱으로 끌어 놓으면 그 덱에 올라간다(덱은 파일 놓기를 받음)
                        TableRow(t).draggable(t.url)
                    }
                }
                .alternatingRowBackgrounds(.enabled)
                .scrollContentBackground(.hidden)
                .background(Theme.well.opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
                .contextMenu(forSelectionType: Track.ID.self) { ids in
                    if ids.count == 1, let id = ids.first, let track = library.tracks.first(where: { $0.id == id }) {
                        Button("덱 A에 올리기") { load(track, into: mixer.deckA) }
                        Button("덱 B에 올리기") { load(track, into: mixer.deckB) }
                    }
                    if !ids.isEmpty {
                        Button(ids.count > 1 ? "자동 믹스에 담기 (\(ids.count)곡)" : "자동 믹스에 담기") {
                            addSelectionToAutoMix(ids)
                        }
                    }
                } primaryAction: { ids in
                    if ids.count == 1, let id = ids.first, let track = library.tracks.first(where: { $0.id == id }) {
                        load(track, into: mixer.deckForQuickLoad)
                    }
                }
                .overlay { emptyOverlay }

                if !library.tracks.isEmpty {
                    Text("두 번 누르면 쉬고 있는 덱에 올라가요 · 줄을 덱으로 끌어 놓아도 돼요 · ⇧·⌘ 누르고 클릭하면 여러 곡 고르기 · 오른쪽 클릭으로 더 보기")
                        .font(.system(size: 11)).foregroundStyle(Theme.sub).lineLimit(1)
                }
            }
        }
    }

    /// 빈 곡 목록이면 처음 쓰는 법 3단계, 검색 결과가 없으면 [검색 지우기]
    @ViewBuilder
    private var emptyOverlay: some View {
        if library.tracks.isEmpty && !library.isScanning {
            VStack(spacing: 8) {
                Text("처음이라면 이렇게 해 보세요").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text)
                VStack(alignment: .leading, spacing: 4) {
                    Text("① 내 음악 폴더를 고르거나, 유튜브에서 곡을 받아 곡을 모아요")
                    Text("② 곡을 두 번 누르거나 덱으로 끌어 놓아 덱에 올려요")
                    Text("③ 덱의 재생 단추를 누르고, 크로스페이더로 다른 덱 곡으로 넘겨요")
                }
                .font(.system(size: 12)).foregroundStyle(Theme.sub)
                HStack(spacing: 6) {
                    Button("음악 폴더 고르기…") { chooseFolder() }
                        .buttonStyle(DJButtonStyle(isOn: true, tint: Theme.text, small: true))
                    Button("유튜브에서 받기") { tab = .youtube }
                        .buttonStyle(DJButtonStyle(small: true))
                }
            }
            .padding(14)
        } else if !library.tracks.isEmpty && visibleTracks.isEmpty {
            VStack(spacing: 8) {
                Text("'\(search.trimmingCharacters(in: .whitespaces))'에 맞는 곡이 없어요")
                    .font(.system(size: 12)).foregroundStyle(Theme.sub)
                Button("검색 지우기") { search = "" }
                    .buttonStyle(DJButtonStyle(small: true))
            }
        }
    }

    private var newBadge: some View {
        Text("새로")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(Theme.ok)
            .padding(.horizontal, 5).padding(.vertical, 0)
            .background(Capsule().fill(Theme.ok.opacity(0.16)))
            .help("하루 안에 들어온 곡이에요")
    }

    /// "음악 폴더 6곡 · 받은 곡 8곡"
    private var countLine: String {
        var parts: [String] = []
        let downloaded = downloadedCount
        let mine = library.tracks.count - downloaded
        if library.folderURL != nil { parts.append("음악 폴더 \(mine)곡") }
        if library.downloadsFolderURL != nil { parts.append("받은 곡 \(downloaded)곡") }
        if parts.isEmpty { parts.append("\(library.tracks.count)곡") }
        if library.isScanning { parts.append("읽는 중…") }
        return parts.joined(separator: " · ")
    }

    private var downloadedCount: Int {
        guard let dir = library.downloadsFolderURL?.standardizedFileURL else { return 0 }
        return library.tracks.reduce(0) { $0 + ($1.url.standardizedFileURL.deletingLastPathComponent() == dir ? 1 : 0) }
    }

    private var analyzeTitle: String {
        library.isAnalyzingAll
            ? "분석 멈추기 (\(library.analyzedCount)/\(library.tracks.count)곡)"
            : "BPM 모두 분석"
    }

    private var visibleTracks: [Track] {
        let q = search.trimmingCharacters(in: .whitespaces)
        let filtered = q.isEmpty ? library.tracks : library.tracks.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q)
        }
        return filtered.sorted(using: sortOrder)
    }

    // MARK: 구할 곡 메모 → 유튜브

    /// 구할 곡 메모 → 유튜브 찾기 탭으로 넘어가 그 검색어로 바로 찾는다(받기 도구가 없으면 칸에만 넣음)
    private func searchYouTube(_ item: WishItem) {
        let q = item.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        youtubeInput = q
        wishSearch = (q, item.id)
        tab = .youtube
        if downloader.tools != nil { downloader.search(q) }
    }

    /// 새로 시작한 받기가 메모에서 넘긴 검색 결과에서 나왔으면 그 메모와 잇는다
    private func linkWishDownloads() {
        for job in downloader.jobs where !seenJobs.contains(job.id) {
            seenJobs.insert(job.id)
            guard let wish = wishSearch, let video = job.videoID else { continue }
            let q: String?
            switch downloader.searchState {
            case .results(let s, _), .searching(let s): q = s
            default: q = nil
            }
            if q?.trimmingCharacters(in: .whitespacesAndNewlines) == wish.query {
                wishList.link(videoID: video, to: wish.id)
            }
        }
    }

    private var doneVideoIDs: [String] {
        downloader.jobs.compactMap { $0.state == .done ? $0.videoID : nil }
    }

    // MARK: 덱·자동 믹스

    private var selectedTrack: Track? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return library.tracks.first(where: { $0.id == id })
    }

    /// 고른 곡을 지금 표에 보이는 순서대로 자동 믹스 대기열에 담는다
    private func addSelectionToAutoMix(_ ids: Set<Track.ID>) {
        let tracks = visibleTracks.filter { ids.contains($0.id) }
        guard !tracks.isEmpty else { return }
        autoMix?.add(tracks.map { AutoMix.Item($0) })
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

    /// BPM 칸: 값(소수 1자리), 분석 중, 못 찾음, 아직 모름
    @ViewBuilder
    private func bpmCell(_ t: Track) -> some View {
        Group {
            if let bpm = t.bpm {
                Text(String(format: "%.1f", bpm)).font(Theme.mono(12)).foregroundStyle(Theme.text)
            } else {
                switch t.analysis {
                case .analyzing: Text("분석 중…").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.warn)
                case .failed:
                    Text("못 찾음").font(.system(size: 11)).foregroundStyle(Theme.sub)
                        .help("이 곡은 BPM 을 찾지 못했어요. 박이 뚜렷하지 않은 곡이면 그럴 수 있어요")
                case .notYet, .done:
                    Text("–").font(Theme.mono(12)).foregroundStyle(Theme.sub)
                        .help("아직 분석 전이에요. [BPM 모두 분석]을 누르거나 덱에 올리면 찾아요")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// 더한 날: "오늘 14:05" · "어제" · "12/16" · "2025/03/02"
    static func addedText(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "–" }
        let cal = Calendar.current
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        if cal.isDate(date, inSameDayAs: now) {
            f.dateFormat = "HH:mm"
            return "오늘 " + f.string(from: date)
        }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(date, inSameDayAs: y) { return "어제" }
        f.dateFormat = cal.isDate(date, equalTo: now, toGranularity: .year) ? "M/d" : "yyyy/M/d"
        return f.string(from: date)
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
