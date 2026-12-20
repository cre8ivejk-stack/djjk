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
                .disabled(!autoMix.isOn && autoMix.queue.isEmpty)
                .help(!autoMix.isOn && autoMix.queue.isEmpty
                      ? "대기열이 비어 있어요. 먼저 곡을 담아 주세요"
                      : "대기열의 곡을 차례로 쉬는 덱에 올려, 박을 맞춰 자연스럽게 넘겨요")

                DJChoiceMenu(label: "겹치기 \(Int(autoMix.transitionBeats))박",
                             help: "박을 맞춰 넘길 때 두 곡이 겹치는 길이예요. BPM 이 다르면 그 전 32박 동안 지금 곡 빠르기를 다음 곡 쪽으로 천천히 옮겨요. 차이가 커서 박을 못 맞추면 'BPM 차이 클 때'에서 고른 효과로 넘기고, BPM 을 모르면 약 6초 동안 볼륨만 넘겨요") {
                    ForEach(AutoMix.transitionChoices, id: \.self) { b in
                        Button(check(autoMix.transitionBeats == b) + "\(Int(b))박") { autoMix.transitionBeats = b }
                    }
                }

                DJChoiceMenu(label: "방식: \(autoMix.style.rawValue)",
                             help: AutoMix.Style.allCases.map { "\($0.rawValue): \($0.help)" }.joined(separator: "\n")) {
                    ForEach(AutoMix.Style.allCases) { s in
                        Button(check(autoMix.style == s) + s.rawValue) { autoMix.style = s }
                            .help(s.help)
                    }
                }

                DJChoiceMenu(label: "BPM 차이 클 때: \(autoMix.bigGapStyle.rawValue)",
                             help: "두 곡 빠르기 차이가 커서 박을 맞출 수 없을 때 넘기는 효과예요.\n"
                                + AutoMix.BigGapStyle.allCases.map { "\($0.rawValue): \($0.help)" }.joined(separator: "\n")) {
                    ForEach(AutoMix.BigGapStyle.allCases) { s in
                        Button(check(autoMix.bigGapStyle == s) + s.rawValue) { autoMix.bigGapStyle = s }
                            .help(s.help)
                    }
                }

                Button(autoMix.widerBeatMatch ? "박 맞춤 30%까지" : "박 맞춤 16%까지") {
                    autoMix.widerBeatMatch.toggle()
                }
                .buttonStyle(DJButtonStyle(isOn: autoMix.widerBeatMatch, tint: Theme.text, small: true))
                .help(autoMix.widerBeatMatch
                      ? "BPM 차이가 16~30% 인 곡도 두 곡이 빠르기를 반씩 나눠 옮겨 박을 맞춰 섞어요. 그보다 크면 'BPM 차이 클 때' 효과로 넘겨요. 누르면 16% 까지만 박을 맞춰요"
                      : "BPM 차이가 16% 넘으면 'BPM 차이 클 때' 효과로 넘겨요. 누르면 30% 까지 박을 맞춰 섞어요")

                DJChoiceMenu(label: "곡 끝 판단: \(autoMix.silence.rawValue)",
                             help: "곡 끝의 조용한 부분을 어디부터 끝으로 볼지예요. 페이드아웃이 긴 곡은 '작은 소리도 끝으로'를 고르면 더 일찍 넘겨요") {
                    ForEach(AutoMix.Silence.allCases) { s in
                        Button(check(autoMix.silence == s) + s.rawValue) { autoMix.silence = s }
                    }
                }

                Spacer()
                if unknownBPMCount > 0 {
                    Button(library.isAnalyzingAll ? "BPM 분석 중… (멈추기)" : "BPM 먼저 분석 (\(unknownBPMCount)곡)") {
                        library.analyzeAll()
                    }
                    .buttonStyle(DJButtonStyle(isOn: library.isAnalyzingAll, tint: Theme.warn, small: true))
                    .help("대기열에 BPM 을 모르는 곡이 있어요. BPM 을 알아야 박을 맞춰 넘기고 'BPM 가까운 순서로'도 쓸 수 있어요")
                }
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
                if autoMix.isOn {
                    Text(autoMix.status)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .help(autoMix.status)
                } else {
                    Text("① 곡 담기 → ② [자동 믹스 켜기] → ③ 필요하면 아래 칸에서 곡마다 들어올 곳·나갈 곳 찍기")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                        .lineLimit(1)
                        .help("들어올 곳: 이 곡이 자동 믹스로 들어올 때 시작할 자리 · 나갈 곳: 이 곡에서 다음 곡으로 넘기기 시작할 자리. 안 찍으면 곡 끝 소리를 보고 저절로 정해요")
                }
                if case .mixing(let p) = autoMix.phase {
                    ProgressView(value: p).tint(Theme.ok).frame(width: 140)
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
                    Text("대기열이 비어 있어요.\n[내 음악 모두 담기]를 누르거나, 내 음악 탭에서 곡을 골라(⇧·⌘ 누르고 클릭하면 여러 곡) [자동 믹스에 담기]를 눌러 주세요.\n덱에서 곡을 틀고 있으면 그 곡부터 이어서 넘겨요.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.sub)
                }
            }
        }
    }

    private func row(_ item: AutoMix.Item, index: Int) -> some View {
        HStack {
            // 믹스 지점을 찍으면 다시 그리기. 줄마다 .id(pointsVersion) 를 붙이면 모든 줄이 같은 id 가 되어
            // 목록이 첫 줄만 되풀이해 그리므로(2026-12-18 버그) 값만 읽어 둔다
            let _ = autoMix.pointsVersion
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
                Text("믹스 지점").font(.system(size: 11)).foregroundStyle(Theme.warn)
                    .help("이 곡에 들어올 곳·나갈 곳을 찍어 두었어요")
            }
            Text(autoMix.bpm(of: item.url).map { String(format: "%.1f", $0) } ?? "-")
                .monospacedDigit().foregroundStyle(Theme.sub)
            Button("↑") { autoMix.move(item.id, by: -1) }.disabled(index == 0).help("한 칸 위로")
            Button("↓") { autoMix.move(item.id, by: 1) }.disabled(index == autoMix.queue.count - 1).help("한 칸 아래로")
            Button("✕") { autoMix.remove(item.id) }.help("대기열에서 빼기")
        }
        .buttonStyle(DJButtonStyle(small: true, minWidth: 0))
    }

    private func addAllTracks() {
        let tracks = library.tracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        autoMix.add(tracks.map { AutoMix.Item($0) })
    }

    /// 대기열에서 BPM 을 모르는 곡 수
    private var unknownBPMCount: Int {
        autoMix.queue.reduce(0) { $0 + (autoMix.bpm(of: $1.url) == nil ? 1 : 0) }
    }

    private func check(_ on: Bool) -> String { on ? "✓ " : "    " }
}

/// 기기 단추 모양으로 보이는 고르기 메뉴(맥 기본 팝업 대신)
private struct DJChoiceMenu<Items: View>: View {
    let label: String
    let help: String
    @ViewBuilder let items: () -> Items

    var body: some View {
        Menu {
            items()
        } label: {
            HStack(spacing: 4) {
                Text(label)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.text)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.horizontal, 8)
        .frame(minHeight: 22)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(LinearGradient(colors: [Theme.buttonTop, Theme.buttonBottom], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.buttonBorder))
        )
        .help(help)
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
