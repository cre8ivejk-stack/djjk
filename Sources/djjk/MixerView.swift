import SwiftUI
import DJCore

/// 가운데 믹서 칸: 덱별 EQ(고음·중음·저음), 가운데 볼륨 밀대 두 개와 소리 크기 막대, 아래 크로스페이더.
/// 손잡이·밀대는 끌어서 움직이고, 두 번 누르면 처음 값으로 돌아간다.
struct MixerView: View {
    @Bindable var mixer: Mixer

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Text("믹서")
                    .font(.system(size: 11, weight: .bold)).tracking(2)
                    .foregroundStyle(Theme.sub)
                Spacer(minLength: 0)
                ShortcutControls()
            }
            HStack(alignment: .top, spacing: 10) {
                EQColumn(deck: mixer.deckA, name: "A", color: DeckColor.a)
                VStack(spacing: 4) {
                    HStack(alignment: .bottom, spacing: 6) {
                        VolumeFader(deck: mixer.deckA, color: DeckColor.a)
                        LevelMeterBar(meter: mixer.deckA.meter, name: "A")
                        LevelMeterBar(meter: mixer.deckB.meter, name: "B")
                        VolumeFader(deck: mixer.deckB, color: DeckColor.b)
                    }
                    .frame(height: 140)
                    // 볼륨 %: 왼쪽 덱 A · 오른쪽 덱 B
                    HStack(spacing: 0) {
                        Text("\(Int((mixer.deckA.volume * 100).rounded()))").foregroundStyle(DeckColor.a)
                            .frame(width: 26, alignment: .leading)
                        Text("볼륨").foregroundStyle(Theme.sub).fixedSize()
                        Text("\(Int((mixer.deckB.volume * 100).rounded()))").foregroundStyle(DeckColor.b)
                            .frame(width: 26, alignment: .trailing)
                    }
                    .fixedSize()
                    .font(.system(size: 11, weight: .semibold))
                    .help("볼륨 % (왼쪽 덱 A · 오른쪽 덱 B)")
                    SoundSafetyControls(mixer: mixer)
                        .padding(.top, 6)
                }
                .padding(.top, 22)
                EQColumn(deck: mixer.deckB, name: "B", color: DeckColor.b)
            }
            Spacer(minLength: 0)
            VStack(spacing: 5) {
                HStack {
                    Text("A").foregroundStyle(DeckColor.a)
                    Spacer()
                    Text(crossfaderText).foregroundStyle(Theme.sub)
                    Spacer()
                    Text("B").foregroundStyle(DeckColor.b)
                }
                .font(.system(size: 11, weight: .bold))
                Fader(value: $mixer.crossfader, range: -1...1, defaultValue: 0, axis: .horizontal,
                      tint: Theme.text)
                    .frame(height: 26)
            }
            .help("왼쪽 끝은 덱 A만, 오른쪽 끝은 덱 B만, 가운데는 둘 다 들려요. 두 번 누르면 가운데로")
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .djPanel()
    }

    /// 크로스페이더 이름 + 가운데가 아니면 어느 쪽으로 얼마나 갔는지
    private var crossfaderText: String {
        let x = mixer.crossfader
        let p = Int((abs(x) * 100).rounded())
        if p == 0 { return "크로스페이더" }
        return "크로스페이더 \(x < 0 ? "A" : "B")쪽 \(p)%"
    }
}

/// 덱 하나의 EQ 손잡이 세 개 + 필터 손잡이 + 에코 단추
private struct EQColumn: View {
    @Bindable var deck: Deck
    let name: String
    let color: Color

    var body: some View {
        VStack(spacing: 3) {
            Text(name).font(.system(size: 13, weight: .heavy)).foregroundStyle(color)
            Knob(value: $deck.eqHigh, label: "고음", color: color)
            Knob(value: $deck.eqMid, label: "중음", color: color)
            Knob(value: $deck.eqLow, label: "저음", color: color)
            Knob(value: $deck.filter, label: "필터", color: color, range: Deck.filterRange,
                 valueText: Self.filterText, killable: false,
                 helpText: "필터 · 왼쪽으로 돌리면 먹먹하게(고음부터 걷힘), 오른쪽으로 돌리면 가늘게(저음부터 걷힘). 위아래로 끌어서 조절, 두 번 누르면 가운데(그대로)")
            Button("에코") { deck.isEchoOn.toggle() }
                .buttonStyle(DJButtonStyle(isOn: deck.isEchoOn, tint: color, small: true, minWidth: 40))
                .contextMenu {
                    ForEach(Deck.echoBeatChoices, id: \.self) { b in
                        Button((deck.echoBeats == b ? "✓ " : "    ") + "메아리 간격 \(Self.beatText(b))박") { deck.echoBeats = b }
                    }
                }
                .help("에코(메아리) 켜기·끄기. 켜는 동안 소리가 박에 맞춰 되풀이되고, 끄면 남은 메아리가 자연스럽게 사라져요. 오른쪽 클릭으로 메아리 간격(지금 \(Self.beatText(deck.echoBeats))박)을 골라요")
        }
    }

    static func filterText(_ v: Float) -> String {
        let p = Int((abs(v) * 100).rounded())
        if p < 2 { return "그대로" }
        return v < 0 ? "먹먹 \(p)%" : "가늘게 \(p)%"
    }

    static func beatText(_ b: Double) -> String {
        switch b {
        case 0.5: return "1/2"
        case 0.75: return "3/4"
        default: return "\(Int(b))"
        }
    }
}

/// 소리 크기 자동 맞추기 켜기·끄기와 소리 깨짐 막기(리미터) 표시
private struct SoundSafetyControls: View {
    @Bindable var mixer: Mixer

    var body: some View {
        VStack(spacing: 4) {
            Button(mixer.autoGainOn ? "자동 크기 켬" : "자동 크기 끔") { mixer.autoGainOn.toggle() }
                .buttonStyle(DJButtonStyle(isOn: mixer.autoGainOn, tint: Theme.text, small: true, minWidth: 86))
                .help("곡마다 소리 크기를 재서 비슷한 크기로 맞춰요. 지금 덱 A \(gainText(mixer.deckA)) · 덱 B \(gainText(mixer.deckB))")
            TimelineView(.animation(minimumInterval: 1.0 / 15.0)) { _ in
                let over = mixer.limiterOn && mixer.masterMeter.wasOver()
                Button {
                    mixer.limiterOn.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Circle().fill(!mixer.limiterOn ? Theme.sub.opacity(0.4) : (over ? Color(hex: 0xFF4D4D) : Color(hex: 0x3DDC84)))
                            .frame(width: 7, height: 7)
                        Text(mixer.limiterOn ? "깨짐 막기" : "깨짐 막기 끔")
                    }
                }
                .buttonStyle(DJButtonStyle(small: true, minWidth: 86))
                .help(mixer.limiterOn
                      ? "두 곡이 겹쳐 소리가 너무 커지면 순간적으로 눌러 찢어지지 않게 해요. 불이 빨개지면 지금 누르고 있는 거예요(볼륨을 조금 내리면 더 깨끗해요). 누르면 꺼요"
                      : "소리 깨짐 막기가 꺼져 있어요. 누르면 켜요")
            }
        }
    }

    private func gainText(_ deck: Deck) -> String {
        guard deck.loudness != nil else { return deck.isLoaded ? "재는 중" : "-" }
        return String(format: "%+.1f dB", deck.autoGainDB)
    }
}

private struct VolumeFader: View {
    @Bindable var deck: Deck
    let color: Color

    var body: some View {
        Fader(value: $deck.volume, range: 0...1, defaultValue: 1, axis: .vertical, tint: color)
            .frame(width: 28)
            .help("볼륨 \(Int((deck.volume * 100).rounded()))%")
    }
}

/// 소리 크기 막대: 초록→노랑→빨강. 1초에 30번 다시 읽는다
private struct LevelMeterBar: View {
    let meter: LevelMeter
    let name: String

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { _ in
            let level = meter.level
            // 소리 크기를 데시벨로 바꿔 -48dB~0dB 를 막대 길이로
            let db = 20 * log10(max(level, 0.0001))
            let f = CGFloat(min(max(1 + db / 48, 0), 1))
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.track)
                    LinearGradient(stops: [.init(color: Color(hex: 0x3DDC84), location: 0),
                                           .init(color: Color(hex: 0x3DDC84), location: 0.6),
                                           .init(color: Color(hex: 0xFFD23F), location: 0.62),
                                           .init(color: Color(hex: 0xFFD23F), location: 0.85),
                                           .init(color: Color(hex: 0xFF4D4D), location: 0.87)],
                                   startPoint: .bottom, endPoint: .top)
                        .mask(alignment: .bottom) {
                            Rectangle().frame(height: geo.size.height * f)
                        }
                    // 칸 나눔 줄
                    VStack(spacing: 2) {
                        ForEach(0..<20, id: \.self) { _ in Color.clear.frame(maxHeight: .infinity) .overlay(alignment: .bottom) { Rectangle().fill(Theme.track).frame(height: 1) } }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 2))
            }
        }
        .frame(width: 6)
        .help("덱 \(name) 소리 크기")
    }
}

/// EQ 손잡이: 위아래로 끌어 돌리고, 두 번 누르면 가운데(0 dB). 맨 아래는 그 소리를 끔(킬).
/// 금속 머리 + 가운데(0 dB)에서 지금 값까지 덱 색 고리
private struct Knob: View {
    @Binding var value: Float
    let label: String
    let color: Color
    var range: ClosedRange<Float> = Deck.eqRange
    /// 돌리는 동안 보일 값 글(없으면 dB)
    var valueText: ((Float) -> String)? = nil
    /// 맨 아래가 "끔"(킬)인지
    var killable = true
    var helpText: String? = nil

    @State private var dragStart: Float?

    private var fraction: Double {
        Double((value - range.lowerBound) / (range.upperBound - range.lowerBound))
    }
    /// 0 자리(고리 시작점) — EQ 는 0 dB, 필터는 가운데
    private var zeroFraction: Double {
        Double((0 - range.lowerBound) / (range.upperBound - range.lowerBound))
    }

    var body: some View {
        VStack(spacing: 1) {
            ZStack {
                Circle().trim(from: 0, to: 0.75)
                    .stroke(Theme.buttonTop, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle().trim(from: 0.75 * min(fraction, zeroFraction), to: 0.75 * max(fraction, zeroFraction))
                    .stroke(isKilled ? Theme.remaining : color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle()
                    .fill(RadialGradient(colors: [Color(hex: 0x5A5F68), Color(hex: 0x24272C)],
                                         center: UnitPoint(x: 0.4, y: 0.3), startRadius: 0, endRadius: 16))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.12)))
                    .shadow(color: .black.opacity(0.7), radius: 2, y: 2)
                    .padding(6)
                Capsule().fill(Color.white).frame(width: 2, height: 9)
                    .offset(y: -8)
                    .rotationEffect(.degrees(-135 + 270 * fraction))
            }
            .frame(width: 38, height: 38)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    let start = dragStart ?? value
                    if dragStart == nil { dragStart = start }
                    let span = range.upperBound - range.lowerBound
                    let v = start - Float(g.translation.height) / 120 * span
                    value = min(max(v, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in dragStart = nil })
            .onTapGesture(count: 2) { value = 0 }
            // 돌리는 동안은 이름 자리에 지금 값(dB)을 보인다
            Text(dragStart != nil ? shownValue : label)
                .font(.system(size: 11, weight: dragStart != nil ? .bold : .regular))
                .monospacedDigit()
                .foregroundStyle(isKilled ? Theme.remaining : (dragStart != nil ? Theme.text : Theme.sub))
        }
        .help(helpText.map { "\($0) · 지금 \(shownValue)" } ?? "\(label) \(shownValue) · 위아래로 끌어서 조절, 두 번 누르면 가운데")
    }

    private var isKilled: Bool { killable && value <= range.lowerBound + 0.1 }

    private var shownValue: String {
        if isKilled { return "끔" }
        if let valueText { return valueText(value) }
        return String(format: "%+.0f dB", value)
    }
}

/// 밀대(볼륨·크로스페이더): 어디를 잡든 "처음 값 + 움직인 만큼"만 바뀐다(눌러도 값이 튀지 않음).
/// 두 번 누르면 처음 값으로. 어두운 홈 위에 금속 손잡이, 손잡이 가운데 색 줄
struct Fader: View {
    @Binding var value: Float
    let range: ClosedRange<Float>
    let defaultValue: Float
    let axis: Axis
    let tint: Color

    private let capThickness: CGFloat = 14
    @State private var dragStart: Float?

    var body: some View {
        GeometryReader { geo in
            let f = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            let cap = LinearGradient(colors: [Color(hex: 0x4A4E56), Color(hex: 0x2B2E34)], startPoint: .top, endPoint: .bottom)
            ZStack {
                if axis == .vertical {
                    RoundedRectangle(cornerRadius: 3).fill(Theme.track)
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.border))
                        .frame(width: 6)
                    RoundedRectangle(cornerRadius: 3).fill(cap)
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.buttonBorder))
                        .overlay(Rectangle().fill(tint).frame(height: 2).padding(.horizontal, 3))
                        .frame(width: geo.size.width, height: capThickness)
                        .shadow(color: .black.opacity(0.6), radius: 2, y: 2)
                        .position(x: geo.size.width / 2,
                                  y: (1 - f) * (geo.size.height - capThickness) + capThickness / 2)
                } else {
                    RoundedRectangle(cornerRadius: 3).fill(Theme.track)
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.border))
                        .frame(height: 6)
                    Rectangle().fill(Theme.sub.opacity(0.6))
                        .frame(width: 1, height: geo.size.height * 0.6)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    RoundedRectangle(cornerRadius: 3).fill(cap)
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.buttonBorder))
                        .overlay(Rectangle().fill(tint).frame(width: 2).padding(.vertical, 3))
                        .frame(width: 18, height: geo.size.height)
                        .shadow(color: .black.opacity(0.6), radius: 2, y: 2)
                        .position(x: f * (geo.size.width - 18) + 9, y: geo.size.height / 2)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    let start = dragStart ?? value
                    if dragStart == nil { dragStart = start }
                    let span = range.upperBound - range.lowerBound
                    let moved: CGFloat = axis == .vertical
                        ? -g.translation.height / max(1, geo.size.height - capThickness)
                        : g.translation.width / max(1, geo.size.width - 18)
                    let v = start + Float(moved) * span
                    value = min(max(v, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in dragStart = nil })
            .simultaneousGesture(TapGesture(count: 2).onEnded { value = defaultValue })
        }
    }
}
