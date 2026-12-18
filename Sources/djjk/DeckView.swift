import SwiftUI
import UniformTypeIdentifiers
import DJCore

/// 빈 덱의 첫 실행 안내에서 쓰는 동작(곡 목록 쪽으로 이어 줌)
struct DeckGuideActions {
    var chooseMusicFolder: () -> Void = {}
    var openYouTube: () -> Void = {}
}

/// 가운데 덱 한 칸.
struct DeckView: View {
    let label: String
    let deck: Deck
    let mixer: Mixer
    let color: Color
    var guide = DeckGuideActions()

    @State private var isDropTarget = false
    /// 지금 보이는 잠깐 알림(몇 초 뒤 사라짐)
    @State private var shownNotice: Deck.Notice?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                DeckBadge(text: "덱 \(label)", color: color)
                if deck.isSyncOn {
                    Text("싱크").font(.system(size: 11, weight: .bold)).foregroundStyle(color)
                }
                Spacer()
                Button("파일 열기…") { openFile() }
                    .buttonStyle(DJButtonStyle(small: true))
                    .help("맥에 있는 음악 파일을 골라 덱 \(label)에 올려요")
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(deck.title ?? "곡 없음")
                    .font(.system(size: 18, weight: .bold)).lineLimit(1)
                    .foregroundStyle(deck.isLoaded ? Theme.text : Theme.sub)
                    .help(deck.title ?? "")
                Text(deck.artist?.isEmpty == false ? deck.artist! : (deck.isLoaded ? " " : "곡 목록에서 두 번 누르거나 여기로 끌어 놓으세요"))
                    .font(.system(size: 12)).foregroundStyle(Theme.sub).lineLimit(1)
                    .help(deck.artist ?? "")
            }

            if deck.isLoaded {
                HStack(alignment: .bottom, spacing: 12) {
                    bpmBox
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("\(formatTime(deck.currentTime)) / \(formatTime(deck.duration))")
                            .font(Theme.mono(13)).foregroundStyle(Theme.text)
                        remainingText
                    }
                }

                OverviewWaveform(deck: deck, color: color).frame(height: 40)
            } else {
                firstRunGuide
            }

            HStack(spacing: 10) {
                Button { deck.cue() } label: { Text("CUE") }
                    .buttonStyle(RoundDeckButtonStyle(color: Theme.cue, size: 48))
                    .disabled(!deck.isLoaded)
                    .help("큐: 재생 중에 누르면 큐 자리로 돌아가 멈춰요. 멈춰 있을 때 누르면 그 자리가 새 큐 자리가 돼요"
                          + keyHint("Z", "M"))
                Button { mixer.togglePlay(deck) } label: {
                    Image(systemName: deck.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 18, weight: .bold))
                }
                .buttonStyle(RoundDeckButtonStyle(color: Theme.play, isOn: deck.isPlaying, size: 48))
                .disabled(!deck.isLoaded)
                .help((deck.isPlaying ? "일시정지" : "재생") + keyHint("X", ","))
                Spacer(minLength: 0)
                Button("싱크") { mixer.toggleSync(deck) }
                    .buttonStyle(DJButtonStyle(isOn: deck.isSyncOn, tint: color))
                    .disabled(!canSync && !deck.isSyncOn)
                    .help((canSync || deck.isSyncOn
                          ? "싱크: 다른 덱의 빠르기(BPM)에 맞춰요. 둘 다 재생 중이면 박 위치까지 맞춰요. 켜 두면 다른 덱 템포를 계속 따라가요"
                          : "싱크: 두 덱 모두 곡을 올리고 BPM 분석이 끝나야 쓸 수 있어요") + keyHint("A", "J"))
                Button("키락") { deck.keyLock.toggle() }
                    .buttonStyle(DJButtonStyle(isOn: deck.keyLock, tint: color))
                    .help("키락(음 높이 고정): 켜면 템포를 바꿔도 노래 음 높이가 그대로예요")
                Button("박 맞춤") { deck.quantize.toggle() }
                    .buttonStyle(DJButtonStyle(isOn: deck.quantize, tint: color))
                    .help("박 맞춤(퀀타이즈): 켜면 큐·핫큐·루프를 가장 가까운 박에 맞추고, 핫큐로 뛰어도 박이 어긋나지 않아요. 처음엔 켜 두는 걸 권해요")
                Button("처음으로") { deck.stop() }
                    .buttonStyle(DJButtonStyle())
                    .disabled(!deck.isLoaded || deck.isPlaying)
                    .help(deck.isPlaying ? "처음으로: 재생 중에는 쓸 수 없어요. 먼저 멈춰 주세요"
                                         : "처음으로: 곡 맨 앞으로 돌아가요")
            }

            HStack(spacing: 6) {
                DeckRowLabel(text: "핫큐")
                ForEach(0..<Deck.hotCueCount, id: \.self) { i in hotCueButton(i) }
            }
            .disabled(!deck.isLoaded)

            HStack(spacing: 4) {
                DeckRowLabel(text: "루프")
                ForEach(Deck.loopBeatChoices, id: \.self) { b in
                    let on = deck.loop.map { abs($0.beats - b) < 1e-9 } ?? false
                    Button(beatLabel(b)) { deck.beatLoop(b) }
                        .buttonStyle(DJButtonStyle(isOn: on, tint: LoopColor.on, small: true))
                        .help("\(beatLabel(b))박 루프: 지금 자리 바로 앞 박부터 되풀이해요. 다시 누르면 풀려요")
                }
                Button("÷2") { deck.halveLoop() }
                    .buttonStyle(DJButtonStyle(small: true)).help("루프 길이를 반으로" + keyHint("W", "I"))
                Button("×2") { deck.doubleLoop() }
                    .buttonStyle(DJButtonStyle(small: true)).help("루프 길이를 두 배로" + keyHint("E", "O"))
                Spacer(minLength: 0)
                Button("루프 끄기") { deck.exitLoop() }
                    .buttonStyle(DJButtonStyle(isOn: deck.isLoopOn, tint: LoopColor.on, small: true))
                    .disabled(!deck.isLoopOn)
                    .help(deck.isLoopOn ? "루프를 풀고 그대로 이어서 재생해요"
                                        : "루프가 걸려 있지 않아요. 왼쪽 박 단추로 걸어요(루프 켜기/끄기" + keyHint("Q", "U", plain: true) + ")")
            }
            .disabled(!deck.isLoaded)

            HStack(spacing: 6) {
                DeckRowLabel(text: "템포")
                TempoSlider(value: Binding(get: { deck.tempoPercent },
                                           set: { mixer.setTempo(deck, percent: ($0 * 100).rounded() / 100) }),
                            range: deck.tempoRange, tint: color)
                    .frame(height: 18)
                    .help("템포(빠르기): 손잡이를 끌면 움직인 만큼만 바뀌어요. 왼쪽은 느리게, 오른쪽은 빠르게. 직접 움직이면 싱크가 꺼져요. 두 번 누르면 원래 속도로"
                          + keyHint("S·D", "K·L"))
                Text(String(format: "%+.2f%%", deck.tempoPercent))
                    .font(Theme.mono(11))
                    .foregroundStyle(deck.tempoPercent == 0 ? Theme.sub : Theme.text)
                    .frame(width: 54, alignment: .trailing)
                    .help("원래 속도보다 몇 % 빠르게(+)·느리게(-) 트는지")
                Button("0") { mixer.setTempo(deck, percent: 0) }
                    .buttonStyle(DJButtonStyle(small: true))
                    .help("템포를 원래 속도로")
                Menu {
                    ForEach(Deck.tempoRanges, id: \.self) { r in
                        Button("±\(Int(r))%") { deck.tempoRange = r }
                    }
                } label: {
                    Text("±\(Int(deck.tempoRange))%").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(color)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .tint(color)
                .fixedSize()
                .help("템포 밀대 범위: 밀대 끝까지 밀었을 때 원래 속도에서 몇 %까지 바뀌는지예요. 작을수록 곱게 맞추기 쉬워요")
            }
            .disabled(!deck.isLoaded)

            if let msg = deck.errorMessage {
                Text(msg).font(.system(size: 11)).foregroundStyle(Theme.remaining)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .foregroundStyle(Theme.text)
        .djPanel(highlight: isDropTarget ? color : nil)
        .overlay(alignment: .top) { noticeBanner }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { $0.isFileURL }) else { return false }
            deck.load(url: url)
            return true
        } isTargeted: { isDropTarget = $0 }
        .task(id: deck.notice?.id) {
            // 새 알림이 오면 보이고 2.5초 뒤 감춘다
            guard let n = deck.notice else { return }
            withAnimation(.easeOut(duration: 0.15)) { shownNotice = n }
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.3)) { if shownNotice?.id == n.id { shownNotice = nil } }
        }
    }

    private var canSync: Bool {
        deck.beatGrid != nil && mixer.other(deck).beatGrid != nil
    }

    /// 단추 설명 끝에 붙이는 단축키 글자(덱 A·B 에 따라)
    private func keyHint(_ a: String, _ b: String, plain: Bool = false) -> String {
        let key = label == "A" ? a : b
        return plain ? " 단축키 \(key)" : " (단축키 \(key))"
    }

    /// 남은 시간: 평소엔 흰색, 30초 아래면 빨강(재생 중이면 깜빡임)
    private var remainingText: some View {
        let warn = deck.remainingTime < 30
        let blinkOff = warn && deck.isPlaying && Int(deck.currentTime * 2) % 2 == 1
        return Text("-" + formatTime(deck.remainingTime))
            .font(Theme.mono(20, .bold))
            .foregroundStyle(warn ? Theme.remaining : Theme.text)
            .opacity(blinkOff ? 0.35 : 1)
            .help(warn ? "남은 시간: 30초도 안 남았어요" : "남은 시간")
    }

    /// 곡이 없을 때: 처음 쓰는 사람을 위한 3단계 안내
    private var firstRunGuide: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                stepNumber(1)
                Text("곡 가져오기").font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                Button("음악 폴더 고르기") { guide.chooseMusicFolder() }
                    .buttonStyle(DJButtonStyle(small: true))
                    .help("맥에 있는 음악 폴더를 골라 아래 '내 음악' 목록에 담아요")
                Button("유튜브에서 받기") { guide.openYouTube() }
                    .buttonStyle(DJButtonStyle(small: true))
                    .help("아래 '유튜브 찾기' 탭으로 가요")
            }
            HStack(spacing: 6) {
                stepNumber(2)
                Text("아래 곡 목록에서 곡을 두 번 누르거나 여기로 끌어 놓기").font(.system(size: 12))
            }
            HStack(spacing: 6) {
                stepNumber(3)
                Text("▶ 재생, 두 곡을 틀고 가운데 크로스페이더로 섞기").font(.system(size: 12))
            }
        }
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
        .djWell()
    }

    private func stepNumber(_ n: Int) -> some View {
        Text("\(n)").font(.system(size: 11, weight: .heavy))
            .foregroundStyle(Theme.background)
            .frame(width: 18, height: 18)
            .background(Circle().fill(color))
    }

    /// 덱 위쪽에 잠깐 뜨는 알림 띠
    @ViewBuilder
    private var noticeBanner: some View {
        if let n = shownNotice {
            Text(n.text)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text)
                .lineLimit(2)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7).fill(Theme.panelTop))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(color.opacity(0.8)))
                .shadow(color: .black.opacity(0.6), radius: 6, y: 2)
                .padding(.top, 40).padding(.horizontal, 16)
                .transition(.opacity)
                .allowsHitTesting(false)
        }
    }

    /// BPM: 지금 템포가 반영된 값, 아래 줄에 원래 값. ÷2·×2 바로잡기는 오른쪽 클릭 메뉴
    private var bpmBox: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(deck.currentBPM.map { String(format: "%.2f", $0) } ?? "–")
                    .font(Theme.mono(28, .bold))
                    .foregroundStyle(deck.isSyncOn ? color : Theme.text)
                Text("BPM").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.sub)
            }
            HStack(spacing: 4) {
                if deck.isAnalyzingBPM {
                    Text("분석 중…").foregroundStyle(Theme.warn)
                } else if let bpm = deck.bpm {
                    Text(String(format: "원래 %.2f", bpm)).font(Theme.mono(11)).foregroundStyle(Theme.sub)
                } else if deck.isLoaded {
                    Text("박자를 못 찾았어요").foregroundStyle(Theme.sub)
                } else {
                    Text(" ")
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.sub)
        }
        .frame(minWidth: 110, alignment: .leading)
        .contentShape(Rectangle())
        .contextMenu {
            Button("BPM 반으로 (÷2) — 분석값이 실제의 두 배일 때") { deck.halveBPM() }
                .disabled(deck.bpm == nil)
            Button("BPM 두 배로 (×2) — 분석값이 실제의 절반일 때") { deck.doubleBPM() }
                .disabled(deck.bpm == nil)
        }
        .help(deck.bpm == nil
              ? "BPM(1분에 박이 몇 번): 곡을 올리면 자동으로 분석해요"
              : "BPM(1분에 박이 몇 번). 위는 템포를 반영한 지금 값, 아래는 원래 값이에요. 분석이 두 배·절반으로 잡혔으면 오른쪽 클릭으로 ÷2·×2")
    }

    /// 핫큐 단추: 비어 있으면 어두운 칸, 저장돼 있으면 핫큐 색으로 빛남. Shift 를 누른 채 누르거나 오른쪽 클릭 메뉴로 지운다
    @ViewBuilder
    private func hotCueButton(_ i: Int) -> some View {
        let isSet = deck.hotCues[i] != nil
        let action = {
            if NSEvent.modifierFlags.contains(.shift) { deck.clearHotCue(i) } else { mixer.hotCue(deck, i) }
        }
        let key = label == "A" ? "\(i + 1)" : "\((i + 7) % 10)"
        Button(action: action) {
            Text("\(i + 1)").font(.system(size: 12, weight: .heavy)).frame(maxWidth: .infinity)
        }
        .buttonStyle(HotCueButtonStyle(color: HotCueColor.of(i), isSet: isSet))
        .contextMenu {
            Button("핫큐 \(i + 1) 지우기") { deck.clearHotCue(i) }.disabled(!isSet)
        }
        .help(isSet
              ? "핫큐 \(i + 1) (\(formatTime(deck.hotCues[i]))): 누르면 그 자리로 가요. 지우려면 Shift 를 누른 채 누르거나 오른쪽 클릭 (단축키 \(key), 지우기 Shift+\(key))"
              : "핫큐 \(i + 1): 누르면 지금 자리를 저장해요 (단축키 \(key))")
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

/// 덱 안 칸 이름(핫큐·루프·템포)
private struct DeckRowLabel: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.sub)
            .frame(width: 32, alignment: .leading)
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

/// 템포 밀대: 가운데(0%)에서 지금 값까지 덱 색으로 채움.
/// 어디를 잡든 "처음 값 + 움직인 만큼"만 바뀐다(눌러도 템포가 튀지 않음). 두 번 누르면 0%
private struct TempoSlider: View {
    @Binding var value: Double
    let range: Double
    let tint: Color
    @Environment(\.isEnabled) private var isEnabled
    @State private var dragStart: Double?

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
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    let start = dragStart ?? value
                    if dragStart == nil { dragStart = start }
                    let moved = Double(g.translation.width / max(1, w - thumbW)) * 2 * range
                    value = min(max(start + moved, -range), range)
                }
                .onEnded { _ in dragStart = nil })
            .simultaneousGesture(TapGesture(count: 2).onEnded { value = 0 })
        }
        .opacity(isEnabled ? 1 : 0.5)
    }
}
