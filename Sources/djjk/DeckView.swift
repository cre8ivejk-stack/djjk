import SwiftUI
import UniformTypeIdentifiers
import DJCore

/// 가운데 덱 한 칸. deck 이 nil 이면 아직 만들지 않은 덱(틀만 보임).
struct DeckView: View {
    let label: String
    let deck: Deck?
    let color: Color

    @State private var isDropTarget = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("덱 \(label)").font(.headline).foregroundStyle(color)
                Spacer()
                if let deck {
                    Button("파일 열기…") { openFile(into: deck) }
                        .controlSize(.small)
                } else {
                    Text("다음 단계에서 열려요").font(.caption).foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(deck?.title ?? "곡 없음")
                    .font(.title2.weight(.semibold)).lineLimit(1)
                Text(deck?.artist?.isEmpty == false ? deck!.artist! : " ")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }

            HStack(alignment: .firstTextBaseline, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("–").font(.title2.weight(.semibold).monospacedDigit())
                    Text("BPM").font(.caption).foregroundStyle(.secondary)
                }
                .help("BPM 자동 분석은 다음 단계에서 들어가요")
                Text("\(formatTime(deck?.currentTime ?? 0)) / \(formatTime(deck?.duration ?? 0))")
                    .font(.callout.monospacedDigit())
                Text("남은 시간 \(formatTime(deck?.remainingTime ?? 0))")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }

            if let deck {
                OverviewWaveform(deck: deck, color: color).frame(height: 40)
            } else {
                RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.45)).frame(height: 40)
            }

            HStack(spacing: 6) {
                Button {
                    deck?.togglePlay()
                } label: {
                    Label(deck?.isPlaying == true ? "일시정지" : "재생",
                          systemImage: deck?.isPlaying == true ? "pause.fill" : "play.fill")
                        .frame(minWidth: 70)
                }
                .disabled(deck?.isLoaded != true)
                Button {
                    deck?.stop()
                } label: {
                    Label("정지", systemImage: "stop.fill")
                }
                .disabled(deck?.isLoaded != true)
                Group {
                    Button("큐") {}
                    Button("싱크") {}
                    Button("키락") {}
                }
                .disabled(true)
                .help("다음 단계에서 들어가요")
            }

            HStack(spacing: 6) {
                Text("핫큐").font(.caption).foregroundStyle(.secondary).frame(width: 28, alignment: .leading)
                ForEach(1...4, id: \.self) { n in Button("\(n)") {}.frame(width: 34) }
                Spacer().frame(width: 10)
                Text("루프").font(.caption).foregroundStyle(.secondary)
                Button("4박") {}
                Button("8박") {}
                Button("끄기") {}
            }
            .controlSize(.small)
            .disabled(true)
            .help("다음 단계에서 들어가요")

            HStack {
                Text("템포").font(.caption).foregroundStyle(.secondary)
                Slider(value: .constant(0), in: -8...8)
                Text("±8%").font(.caption).foregroundStyle(.secondary)
            }
            .disabled(true)
            .help("다음 단계에서 들어가요")

            if let msg = deck?.errorMessage {
                Text(msg).font(.caption).foregroundStyle(.red)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .stroke(isDropTarget ? color : Color.white.opacity(0.12), lineWidth: isDropTarget ? 2 : 1))
        )
        .dropDestination(for: URL.self) { urls, _ in
            guard let deck, let url = urls.first(where: { $0.isFileURL }) else { return false }
            deck.load(url: url)
            return true
        } isTargeted: { isDropTarget = deck != nil && $0 }
    }

    private func openFile(into deck: Deck) {
        let panel = NSOpenPanel()
        panel.title = "덱 \(label)에 올릴 음악 파일 고르기"
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            deck.load(url: url)
        }
    }
}
