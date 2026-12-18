import SwiftUI
import DJCore

/// 아래 곡 목록 칸. 탭: 내 음악 / 유튜브 찾기 / 구할 곡 메모
struct LibraryView: View {
    let library: Library
    let deckA: Deck

    enum Tab: String, CaseIterable, Identifiable {
        case mine = "내 음악", youtube = "유튜브 찾기", wishlist = "구할 곡 메모"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .mine
    @State private var search = ""
    @State private var selection: Track.ID?
    @State private var sortOrder = [KeyPathComparator(\Track.title)]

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
            case .youtube: placeholder("유튜브에서 곡을 찾아 미리 듣는 칸이에요. 다음 단계에서 만들어요.")
            case .wishlist: placeholder("구할 곡을 적어 두는 메모 칸이에요. 다음 단계에서 만들어요.")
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
                Text("\(library.tracks.count)곡" + (library.isScanning ? " · 읽는 중…" : ""))
                    .font(.caption).foregroundStyle(.secondary)
                Button("음악 폴더 고르기…") { chooseFolder() }
                    .controlSize(.small)
                Spacer()
            }
            .frame(width: 150, alignment: .leading)

            Table(visibleTracks, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("제목", value: \.title)
                TableColumn("아티스트", value: \.artist)
                TableColumn("BPM") { _ in Text("-").foregroundStyle(.secondary) }.width(50)
                TableColumn("키") { _ in Text("-").foregroundStyle(.secondary) }.width(40)
                TableColumn("길이", value: \.durationSortKey) { t in
                    Text(formatTime(t.duration)).monospacedDigit()
                }.width(60)
                TableColumn("분석") { _ in Text("대기").foregroundStyle(.secondary) }.width(60)
            }
            .contextMenu(forSelectionType: Track.ID.self) { ids in
                if let id = ids.first, let track = library.tracks.first(where: { $0.id == id }) {
                    Button("덱 A에 올리기") { load(track) }
                }
            } primaryAction: { ids in
                if let id = ids.first, let track = library.tracks.first(where: { $0.id == id }) {
                    load(track)
                }
            }
            .overlay {
                if library.tracks.isEmpty && !library.isScanning {
                    Text("[음악 폴더 고르기…]를 눌러 내 음악 폴더를 골라 주세요.\n곡을 두 번 누르면 덱 A에 올라가요.")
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

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func load(_ track: Track) {
        deckA.load(url: track.url, title: track.title, artist: track.artist)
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
