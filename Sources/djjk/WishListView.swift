import SwiftUI
import DJCore

/// 곡 목록의 '구할 곡 메모' 탭: 나중에 구할 곡을 적고, 고치고, 지우고, 유튜브 찾기로 바로 넘긴다.
struct WishListView: View {
    let wishList: WishList
    /// [유튜브에서 찾기]를 누르면 그 메모를 넘긴다(그 검색 결과에서 받으면 자동으로 '구했어요')
    let onSearchYouTube: (WishItem) -> Void

    @State private var title = ""
    @State private var artist = ""
    @State private var note = ""
    @State private var editing: WishItem?
    @State private var deleting: WishItem?
    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField("제목 (꼭 적기)", text: $title)
                    .focused($titleFocused)
                    .djField()
                    .frame(minWidth: 180)
                TextField("아티스트", text: $artist).djField().frame(width: 160)
                TextField("메모 (어디서 들었는지 등)", text: $note).djField()
                Button("적기", action: add)
                    .buttonStyle(DJButtonStyle(isOn: true, tint: Theme.text, minWidth: 54))
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .textFieldStyle(.plain)
            .onSubmit(add)

            List {
                ForEach(wishList.items) { item in
                    WishRow(item: item,
                            onToggle: { wishList.setFound(item.id, $0) },
                            onSearch: { onSearchYouTube(item) },
                            onEdit: { editing = item },
                            onDelete: { deleting = item })
                }
            }
            .djListWell()
            .overlay {
                if wishList.items.isEmpty {
                    Text("나중에 구하고 싶은 곡을 위 칸에 적고 [적기]를 누르세요. 앱을 꺼도 남아요.\n적어 둔 곡의 [유튜브에서 찾기]를 누르면 '유튜브 찾기' 탭에서 바로 찾아 줘요.\n그 결과에서 곡을 다 받으면 메모가 저절로 '구했어요'로 바뀌어요.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.sub)
                }
            }
        }
        .sheet(item: $editing) { item in
            WishEditSheet(item: item) { wishList.update($0) }
        }
        .confirmationDialog("이 곡을 메모에서 지울까요?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { item in
            Button("지우기", role: .destructive) { wishList.remove(item.id) }
            Button("취소", role: .cancel) {}
        } message: { item in
            Text(item.artist.isEmpty ? item.title : "\(item.artist) — \(item.title)")
        }
    }

    private func add() {
        guard wishList.add(title: title, artist: artist, note: note) != nil else { return }
        title = ""; artist = ""; note = ""
        titleFocused = true
    }
}

/// 메모 한 줄: [구함 체크] 제목 · 아티스트 / 메모 · [유튜브에서 찾기] [고치기] [지우기]
private struct WishRow: View {
    let item: WishItem
    let onToggle: (Bool) -> Void
    let onSearch: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button { onToggle(!item.found) } label: {
                Image(systemName: item.found ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(item.found ? Theme.ok : Theme.sub)
            }
            .buttonStyle(.plain)
            .help(item.found ? "구했어요 — 누르면 표시를 지워요"
                             : "구했으면 눌러 표시해요. 메모에서 찾아 받은 곡은 저절로 표시돼요")
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.text)
                        .lineLimit(1).strikethrough(item.found)
                    if !item.artist.isEmpty {
                        Text("· " + item.artist).font(.system(size: 12)).lineLimit(1).foregroundStyle(Theme.sub)
                    }
                    if item.found {
                        Text("구했어요")
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.ok)
                            .padding(.horizontal, 7).padding(.vertical, 1)
                            .background(Capsule().fill(Theme.ok.opacity(0.14)))
                    }
                }
                if !item.note.isEmpty {
                    Text(item.note).font(.system(size: 11)).foregroundStyle(Theme.sub).lineLimit(1).help(item.note)
                }
            }
            .opacity(item.found ? 0.6 : 1)
            Spacer()
            HStack(spacing: 4) {
                Button("유튜브에서 찾기", action: onSearch)
                    .buttonStyle(DJButtonStyle(small: true))
                    .help("'유튜브 찾기' 탭으로 넘어가 \(item.searchQuery) 로 찾아요")
                Button("고치기", action: onEdit).buttonStyle(DJButtonStyle(small: true))
                Button("지우기", action: onDelete).buttonStyle(DJButtonStyle(tint: Theme.danger, small: true))
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onEdit)
        .contextMenu {
            Button("유튜브에서 찾기", action: onSearch)
            Button("고치기", action: onEdit)
            Button(item.found ? "구함 표시 지우기" : "구했어요로 표시") { onToggle(!item.found) }
            Divider()
            Button("지우기", role: .destructive, action: onDelete)
        }
    }
}

/// 고치기 창
private struct WishEditSheet: View {
    @State var item: WishItem
    let onSave: (WishItem) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("구할 곡 고치기").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("제목").font(.system(size: 11)).foregroundStyle(Theme.sub)
                    TextField("제목", text: $item.title).textFieldStyle(.plain).djField()
                }
                GridRow {
                    Text("아티스트").font(.system(size: 11)).foregroundStyle(Theme.sub)
                    TextField("아티스트", text: $item.artist).textFieldStyle(.plain).djField()
                }
                GridRow {
                    Text("메모").font(.system(size: 11)).foregroundStyle(Theme.sub)
                    TextField("메모", text: $item.note, axis: .vertical).lineLimit(2...4)
                        .textFieldStyle(.plain).djField()
                }
                GridRow {
                    Text("")
                    Toggle("구했어요", isOn: $item.found).toggleStyle(.checkbox).foregroundStyle(Theme.text)
                }
            }
            HStack {
                Spacer()
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(DJButtonStyle(small: true))
                Button("저장") { onSave(item); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(DJButtonStyle(isOn: true, tint: Theme.text, small: true))
                    .disabled(item.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 420)
        .background(Theme.background)
        .preferredColorScheme(.dark)
    }
}
