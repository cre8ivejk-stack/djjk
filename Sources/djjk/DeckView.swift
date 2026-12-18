import SwiftUI
import UniformTypeIdentifiers
import DJCore

/// 가운데 덱 한 칸.
struct DeckView: View {
    let label: String
    let deck: Deck
    let mixer: Mixer
    let color: Color

    @State private var isDropTarget = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                DeckBadge(text: "덱 \(label)", color: color)
                if deck.isSyncOn {
                    Text("싱크").font(.system(size: 10, weight: .bold)).foregroundStyle(color)
                }
                Spacer()
                Button("파일 열기…") { openFile() }
                    .buttonStyle(DJButtonStyle(small: true))
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(deck.title ?? "곡 없음")
                    .font(.system(size: 18, weight: .bold)).lineLimit(1)
                    .foregroundStyle(deck.isLoaded ? Theme.text : Theme.sub)
                Text(deck.artist?.isEmpty == false ? deck.artist! : (deck.isLoaded ? " " : "곡 목록에서 두 번 누르거나 여기로 끌어 놓으세요"))
                    .font(.system(size: 12)).foregroundStyle(Theme.sub).lineLimit(1)
            }

            HStack(alignment: .bottom, spacing: 12) {
                bpmBox
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    Text("\(formatTime(deck.currentTime)) / \(formatTime(deck.duration))")
                        .font(Theme.mono(13)).foregroundStyle(Theme.text)
                    Text("-" + formatTime(deck.remainingTime))
                        .font(Theme.mono(20, .bold))
                        .foregroundStyle(deck.isLoaded && deck.remainingTime < 30 && deck.isPlaying
                                         ? Theme.remaining : Theme.remaining.opacity(0.85))
                        .help("남은 시간")
                }
            }

            OverviewWaveform(deck: deck, color: color).frame(height: 40)

            HStack(spacing: 10) {
                Button { deck.cue() } label: { Text("CUE") }
                    .buttonStyle(RoundDeckButtonStyle(color: Theme.cue, size: 48))
                    .disabled(!deck.isLoaded)
                    .help("재생 중에 누르면 큐 위치로 돌아가 멈춰요. 멈춰 있을 때 누르면 그 자리가 큐 위치가 돼요")
                Button { mixer.togglePlay(deck) } label: {
                    Image(systemName: deck.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 18, weight: .bold))
                }
                .buttonStyle(RoundDeckButtonStyle(color: Theme.play, isOn: deck.isPlaying, size: 48))
                .disabled(!deck.isLoaded)
                .help(deck.isPlaying ? "일시정지" : "재생")
                Spacer(minLength: 0)
                Button("싱크") { mixer.toggleSync(deck) }
                    .buttonStyle(DJButtonStyle(isOn: deck.isSyncOn, tint: color))
                    .disabled(!canSync && !deck.isSyncOn)
                    .help(canSync || deck.isSyncOn
                          ? "다른 덱의 템포에 맞춰요. 둘 다 재생 중이면 박 위치까지 맞춰요. 켜 두면 다른 덱 템포를 계속 따라가요"
                          : "두 덱 모두 곡을 올리고 BPM 분석이 끝나야 쓸 수 있어요")
                Button("키락") { deck.keyLock.toggle() }
                    .buttonStyle(DJButtonStyle(isOn: deck.keyLock, tint: color))
                    .help("켜면 템포를 바꿔도 음 높이가 그대로예요")
                Button("Q") { deck.quantize.toggle() }
                    .buttonStyle(DJButtonStyle(isOn: deck.quantize, tint: color))
                    .help("퀀타이즈: 켜면 큐·핫큐·루프를 가장 가까운 박에 맞추고, 핫큐로 뛰어도 박이 어긋나지 않아요")
                Button { deck.stop() } label: { Image(systemName: "stop.fill") }
                    .buttonStyle(DJButtonStyle())
                    .disabled(!deck.isLoaded)
                    .help("정지: 멈추고 곡 처음으로")
            }

            HStack(spacing: 6) {
                RowLabel(text: "핫큐")
                ForEach(0..<Deck.hotCueCount, id: \.self) { i in hotCueButton(i) }
            }
            .disabled(!deck.isLoaded)

            HStack(spacing: 4) {
                RowLabel(text: "루프")
                ForEach(Deck.loopBeatChoices, id: \.self) { b in
                    let on = deck.loop.map { abs($0.beats - b) < 1e-9 } ?? false
                    Button(beatLabel(b)) { deck.beatLoop(b) }
                        .buttonStyle(DJButtonStyle(isOn: on, tint: LoopColor.on, small: true))
                        .help("\(beatLabel(b))박 루프. 다시 누르면 풀려요")
                }
                Button("÷2") { deck.halveLoop() }
                    .buttonStyle(DJButtonStyle(small: true)).help("루프 길이를 반으로")
                Button("×2") { deck.doubleLoop() }
                    .buttonStyle(DJButtonStyle(small: true)).help("루프 길이를 두 배로")
                Spacer(minLength: 0)
                Button(deck.isLoopOn ? "루프 끄기" : "\(beatLabel(deck.loopBeats))박 루프") { deck.toggleLoop() }
                    .buttonStyle(DJButtonStyle(isOn: deck.isLoopOn, tint: LoopColor.on, small: true))
                    .help(deck.isLoopOn ? "루프를 풀고 그대로 이어서 재생해요"
                                        : "지금 자리 바로 앞 박부터 \(beatLabel(deck.loopBeats))박을 되풀이해요")
            }
            .disabled(!deck.isLoaded)

            HStack(spacing: 6) {
                RowLabel(text: "템포")
                TempoSlider(value: Binding(get: { deck.tempoPercent },
                                           set: { mixer.setTempo(deck, percent: ($0 * 100).rounded() / 100) }),
                            range: deck.tempoRange, tint: color)
                    .frame(height: 18)
                    .help("왼쪽은 느리게, 오른쪽은 빠르게. 직접 움직이면 싱크가 꺼져요. 두 번 누르면 원래 속도로")
                Text(String(format: "%+.2f%%", deck.tempoPercent))
                    .font(Theme.mono(11))
                    .foregroundStyle(deck.tempoPercent == 0 ? Theme.sub : Theme.text)
                    .frame(width: 54, alignment: .trailing)
                Button("0") { mixer.setTempo(deck, percent: 0) }
                    .buttonStyle(DJButtonStyle(small: true))
                    .help("템포를 원래 속도로")
                Menu {
                    ForEach(Deck.tempoRanges, id: \.self) { r in
                        Button("±\(Int(r))%") { deck.tempoRange = r }
                    }
                } label: {
                    Text("±\(Int(deck.tempoRange))%").font(.system(size: 11, weight: .semibold))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("템포 밀대 범위")
            }
            .disabled(!deck.isLoaded)

            if let msg = deck.errorMessage {
                Text(msg).font(.system(size: 11)).foregroundStyle(Theme.remaining)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .foregroundStyle(Theme.text)
        .djPanel(highlight: isDropTarget ? color : nil)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { $0.isFileURL }) else { return false }
            deck.load(url: url)
            return true
        } isTargeted: { isDropTarget = $0 }
    }

    private var canSync: Bool {
        deck.beatGrid != nil && mixer.other(deck).beatGrid != nil
    }

    /// BPM: 지금 템포가 반영된 값, 아래 줄에 원래 값과 반·두 배 바로잡기
    private var bpmBox: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(deck.currentBPM.map { String(format: "%.2f", $0) } ?? "–")
                    .font(Theme.mono(28, .bold))
                    .foregroundStyle(deck.isSyncOn ? color : Theme.text)
                Text("BPM").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.sub)
            }
            HStack(spacing: 4) {
                if deck.isAnalyzingBPM {
                    Text("분석 중…").foregroundStyle(Theme.warn)
                } else if let bpm = deck.bpm {
                    Text(String(format: "원래 %.2f", bpm)).font(Theme.mono(10)).foregroundStyle(Theme.sub)
                    Button("÷2") { deck.halveBPM() }.help("분석한 BPM 이 실제의 두 배일 때 눌러요")
                    Button("×2") { deck.doubleBPM() }.help("분석한 BPM 이 실제의 절반일 때 눌러요")
                } else if deck.isLoaded {
                    Text("박자를 못 찾았어요").foregroundStyle(Theme.sub)
                } else {
                    Text(" ")
                }
            }
            .buttonStyle(.borderless)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(Theme.sub)
        }
        .frame(minWidth: 110, alignment: .leading)
    }

    /// 핫큐 단추: 비어 있으면 어두운 칸, 저장돼 있으면 핫큐 색으로 빛남. Shift 를 누른 채 누르거나 오른쪽 클릭 메뉴로 지운다
    @ViewBuilder
    private func hotCueButton(_ i: Int) -> some View {
        let isSet = deck.hotCues[i] != nil
        let action = {
            if NSEvent.modifierFlags.contains(.shift) { deck.clearHotCue(i) } else { mixer.hotCue(deck, i) }
        }
        Button(action: action) {
            Text("\(i + 1)").font(.system(size: 12, weight: .heavy)).frame(maxWidth: .infinity)
        }
        .buttonStyle(HotCueButtonStyle(color: HotCueColor.of(i), isSet: isSet))
        .contextMenu {
            Button("핫큐 \(i + 1) 지우기") { deck.clearHotCue(i) }.disabled(!isSet)
        }
        .help(isSet
              ? "핫큐 \(i + 1) (\(formatTime(deck.hotCues[i]))): 누르면 그 자리로 가요. 지우려면 Shift 를 누른 채 누르거나 오른쪽 클릭"
              : "핫큐 \(i + 1): 누르면 지금 자리를 저장해요")
    }

    private func beatLabel(_ b: Double) -> String {
        b < 1 ? "1/\(Int((1 / b).rounded()))" : "\(Int(b))"
    }

    fileprivate func openFile() {
        let panel = NSOpenPanel()
        panel.title = "덱 \(label)에 올릴 음악 파일 고르기"
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            deck.load(url: url)
        }
    }
}

/// 핫큐 패드: 비면 어두운 칸에 흐린 번호, 저장되면 핫큐 색으로 채워 빛남
private struct HotCueButtonStyle: ButtonStyle {
    let color: Color
    let isSet: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(height: 28)
            .foregroundStyle(isSet ? Color.black.opacity(0.85) : Theme.sub)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSet ? AnyShapeStyle(color)
                                : AnyShapeStyle(LinearGradient(colors: [Theme.buttonTop, Theme.buttonBottom],
                                                               startPoint: .top, endPoint: .bottom)))
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(isSet ? color : Theme.buttonBorder))
                    .overlay(alignment: .bottom) {
                        // 비어 있어도 어떤 색 핫큐인지 아래쪽 가는 줄로 보인다
                        if !isSet {
                            Capsule().fill(color.opacity(0.6)).frame(height: 2).padding(.horizontal, 10).padding(.bottom, 3)
                        }
                    }
                    .shadow(color: isSet ? color.opacity(0.5) : .clear, radius: 6)
            )
            .brightness(configuration.isPressed ? -0.1 : 0)
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

/// 템포 밀대: 가운데(0%)에서 지금 값까지 덱 색으로 채움. 두 번 누르면 0%
private struct TempoSlider: View {
    @Binding var value: Double
    let range: Double
    let tint: Color
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, thumbW: CGFloat = 22
            let f = CGFloat((value + range) / (2 * range))
            let x = thumbW / 2 + f * (w - thumbW)
            let mid = w / 2
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track).frame(height: 6)
                    .overlay(Capsule().strokeBorder(Theme.border))
                Rectangle().fill(Theme.sub.opacity(0.6)).frame(width: 1, height: 12)
                    .position(x: mid, y: geo.size.height / 2)
                Capsule().fill(tint)
                    .frame(width: abs(x - mid), height: 6)
                    .position(x: (x + mid) / 2, y: geo.size.height / 2)
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [Color(hex: 0x4A4E56), Color(hex: 0x2B2E34)], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.buttonBorder))
                    .overlay(Rectangle().fill(tint).frame(width: 2).padding(.vertical, 3))
                    .frame(width: thumbW, height: 14)
                    .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                    .position(x: x, y: geo.size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let frac = min(max((g.location.x - thumbW / 2) / max(1, w - thumbW), 0), 1)
                value = -range + Double(frac) * 2 * range
            })
            .simultaneousGesture(TapGesture(count: 2).onEnded { value = 0 })
        }
        .opacity(isEnabled ? 1 : 0.5)
    }
}
