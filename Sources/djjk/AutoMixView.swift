import SwiftUI
import DJCore

/// 곡 목록의 '자동 믹스' 탭: 켜기/끄기, 넘기는 길이·방식·끝 무음 기준, 곡마다 믹스 지점 찍기,
/// 대기열(담기·BPM 가까운 순서 정렬·순서 바꾸기·빼기)
struct AutoMixView: View {
    let autoMix: AutoMix
    let library: Library
    let mixer: Mixer

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button(autoMix.isOn ? "■ 자동 믹스 끄기" : "▶ 자동 믹스 켜기") {
                    autoMix.isOn ? autoMix.stop() : autoMix.start()
                }
                .buttonStyle(DJButtonStyle(isOn: true, tint: autoMix.isOn ? Theme.warn : Theme.ok, small: true))
                .help("대기열의 곡을 차례로 쉬는 덱에 올려, 박을 맞춰 자연스럽게 넘겨요")

                Picker("길이", selection: Binding(get: { autoMix.transitionBeats },
                                                set: { autoMix.transitionBeats = $0 })) {
                    ForEach(AutoMix.transitionChoices, id: \.self) { Text("\(Int($0))박").tag($0) }
                }
                .frame(width: 110)
                .help("박을 맞춰 넘길 때 두 곡이 겹치는 길이예요. BPM 을 모르거나 차이가 크면 약 6초 동안 볼륨만 넘겨요")

                Picker("방식", selection: Binding(get: { autoMix.style }, set: { autoMix.style = $0 })) {
                    ForEach(AutoMix.Style.allCases) { Text($0.rawValue).tag($0) }
                }
                .frame(width: 170)
                .help(AutoMix.Style.allCases.map { "\($0.rawValue): \($0.help)" }.joined(separator: "\n"))

                Picker("끝 무음", selection: Binding(get: { autoMix.silence }, set: { autoMix.silence = $0 })) {
                    ForEach(AutoMix.Silence.allCases) { Text($0.rawValue).tag($0) }
                }
                .frame(width: 200)
                .help("곡 끝의 조용한 부분을 어디부터 끝으로 볼지예요. 페이드아웃이 긴 곡은 '작은 소리도 끝으로'를 고르면 더 일찍 넘겨요")

                Spacer()
                Button("BPM 가까운 순서로") { autoMix.sortByBPM() }
                    .disabled(autoMix.queue.count < 2)
                    .help("지금 곡(없으면 맨 앞 곡)에서 시작해 템포가 가장 가까운 곡이 다음에 오도록 대기열을 다시 줄 세워요. BPM 을 모르는 곡은 뒤로 가요")
                Button("내 음악 모두 담기") { addAllTracks() }
                    .disabled(library.tracks.isEmpty)
                    .help("내 음악 탭의 곡을 제목 순서로 대기열 끝에 담아요")
                Button("비우기") { autoMix.clear() }
                    .disabled(autoMix.queue.isEmpty)
            }
            .buttonStyle(DJButtonStyle(small: true))
            .controlSize(.small)

            HStack(spacing: 8) {
                Text(autoMix.status)
                    .font(.system(size: 12))
                    .foregroundStyle(autoMix.isOn ? Theme.text : Theme.sub)
                    .lineLimit(1)
                    .help(autoMix.status)
                if case .mixing(let p) = autoMix.phase {
                    ProgressView(value: p).frame(width: 140)
                    if autoMix.isBeatMatched {
                        Text("박 맞춤").font(.system(size: 11)).foregroundStyle(Theme.ok)
                    }
                }
            }

            HStack(spacing: 8) {
                MixPointsBox(autoMix: autoMix, deck: mixer.deckA, color: DeckColor.a)
                MixPointsBox(autoMix: autoMix, deck: mixer.deckB, color: DeckColor.b)
            }

            List {
                if let deck = autoMix.currentDeck, autoMix.isOn {
                    HStack {
                        Text("지금").font(.system(size: 11)).foregroundStyle(Theme.sub).frame(width: 34, alignment: .leading)
                        Text("덱 \(deck.name)").font(.system(size: 11, weight: .bold))
                            .foregroundStyle(deck === mixer.deckA ? DeckColor.a : DeckColor.b)
                        Text(deck.title ?? "-").foregroundStyle(Theme.text).lineLimit(1)
                        Spacer()
                        Text(deck.currentBPM.map { String(format: "%.1f", $0) } ?? "-").monospacedDigit()
                            .foregroundStyle(Theme.sub)
                    }
                }
                ForEach(Array(autoMix.queue.enumerated()), id: \.element.id) { index, item in
                    row(item, index: index)
                }
            }
            .djListWell()
            .overlay {
                if autoMix.queue.isEmpty && !autoMix.isOn {
                    Text("대기열이 비어 있어요.\n[내 음악 모두 담기]를 누르거나, 내 음악 탭에서 곡을 오른쪽 클릭해 \"자동 믹스에 담기\"로 넣어 주세요.\n덱에서 곡을 틀고 있으면 그 곡부터 이어서 넘겨요.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.sub)
                }
            }
        }
    }

    private func row(_ item: AutoMix.Item, index: Int) -> some View {
        HStack {
            Text(index == 0 ? "다음" : "\(index + 1)").font(.system(size: 11)).foregroundStyle(Theme.sub)
                .frame(width: 34, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title).foregroundStyle(Theme.text).lineLimit(1)
                if !item.artist.isEmpty {
                    Text(item.artist).font(.system(size: 11)).foregroundStyle(Theme.sub).lineLimit(1)
                }
            }
            Spacer()
            if autoMix.mixIn(for: item.url) != nil || autoMix.mixOut(for: item.url) != nil {
                Text("믹스 지점").font(.system(size: 10)).foregroundStyle(Theme.warn)
                    .help("이 곡에 들어올 곳·나갈 곳을 찍어 두었어요")
            }
            Text(autoMix.bpm(of: item.url).map { String(format: "%.1f", $0) } ?? "-")
                .monospacedDigit().foregroundStyle(Theme.sub)
            Button("↑") { autoMix.move(item.id, by: -1) }.disabled(index == 0).help("한 칸 위로")
            Button("↓") { autoMix.move(item.id, by: 1) }.disabled(index == autoMix.queue.count - 1).help("한 칸 아래로")
            Button("✕") { autoMix.remove(item.id) }.help("대기열에서 빼기")
        }
        .buttonStyle(DJButtonStyle(small: true, minWidth: 0))
        .id(autoMix.pointsVersion)
    }

    private func addAllTracks() {
        let tracks = library.tracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        autoMix.add(tracks.map { AutoMix.Item($0) })
    }
}

/// 덱 하나에 올라간 곡의 믹스 지점(들어올 곳·나갈 곳)을 지금 위치로 찍는 칸
private struct MixPointsBox: View {
    let autoMix: AutoMix
    let deck: Deck
    let color: Color

    var body: some View {
        let _ = autoMix.pointsVersion      // 찍으면 다시 그리기
        let url = deck.fileURL
        let mixIn = url.flatMap { autoMix.mixIn(for: $0) }
        let mixOut = url.flatMap { autoMix.mixOut(for: $0) }
        let show: (Double?) -> String = { $0.map { formatTime($0) } ?? "–" }
        HStack(spacing: 6) {
            Text("덱 \(deck.name)").font(.system(size: 11, weight: .bold)).foregroundStyle(color)
            Text(deck.title ?? "곡 없음").font(.system(size: 11)).lineLimit(1).frame(maxWidth: 120, alignment: .leading)
            Text("들어올 곳 \(show(mixIn))").font(.system(size: 11).monospacedDigit())
            Button("찍기") { autoMix.setMixIn(deck) }
                .help("지금 재생 위치(가까운 박)를 이 곡이 자동 믹스로 들어올 때 시작할 곳으로 저장해요")
            Text("나갈 곳 \(show(mixOut))").font(.system(size: 11).monospacedDigit())
            Button("찍기") { autoMix.setMixOut(deck) }
                .help("지금 재생 위치(가까운 박)를 이 곡에서 다음 곡으로 넘기기 시작할 곳으로 저장해요")
            Button("지우기") { autoMix.clearMixPoints(deck) }
                .disabled(mixIn == nil && mixOut == nil)
                .help("찍어 둔 들어올 곳·나갈 곳을 지우고, 곡 끝 소리를 보고 저절로 정하게 해요")
        }
        .buttonStyle(DJButtonStyle(small: true, minWidth: 0))
        .foregroundStyle(Theme.text)
        .disabled(!deck.isLoaded || !autoMix.canSavePoints)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 5).fill(color.opacity(0.10)))
    }
}

extension AutoMix.Item {
    init(_ track: Track) { self.init(url: track.url, title: track.title, artist: track.artist) }
}
