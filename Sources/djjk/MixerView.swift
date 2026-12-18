import SwiftUI
import DJCore

/// 가운데 믹서 칸: 덱별 EQ(고음·중음·저음)·볼륨, 아래 크로스페이더.
/// 손잡이·밀대는 끌어서 움직이고, 두 번 누르면 처음 값으로 돌아간다.
struct MixerView: View {
    @Bindable var mixer: Mixer

    var body: some View {
        VStack(spacing: 8) {
            Text("믹서").font(.headline)
            HStack(alignment: .top, spacing: 22) {
                ChannelStrip(deck: mixer.deckA, name: "A", color: DeckColor.a)
                ChannelStrip(deck: mixer.deckB, name: "B", color: DeckColor.b)
            }
            Spacer(minLength: 0)
            VStack(spacing: 2) {
                Text("크로스페이더").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Text("A").font(.caption.weight(.semibold)).foregroundStyle(DeckColor.a)
                    Fader(value: $mixer.crossfader, range: -1...1, defaultValue: 0, axis: .horizontal,
                          tint: .white)
                        .frame(height: 22)
                    Text("B").font(.caption.weight(.semibold)).foregroundStyle(DeckColor.b)
                }
            }
            .help("왼쪽 끝은 덱 A만, 오른쪽 끝은 덱 B만, 가운데는 둘 다 들려요. 두 번 누르면 가운데로")
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12)))
        )
    }
}

/// 덱 하나의 믹서 줄
private struct ChannelStrip: View {
    @Bindable var deck: Deck
    let name: String
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(color)
            Knob(value: $deck.eqHigh, label: "고음", color: color)
            Knob(value: $deck.eqMid, label: "중음", color: color)
            Knob(value: $deck.eqLow, label: "저음", color: color)
            Fader(value: $deck.volume, range: 0...1, defaultValue: 1, axis: .vertical, tint: color)
                .frame(width: 22, height: 70)
                .help("볼륨 \(Int((deck.volume * 100).rounded()))%")
            Text("볼륨").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// EQ 손잡이: 위아래로 끌어 돌리고, 두 번 누르면 가운데(0 dB). 맨 아래는 그 소리를 끔(킬).
private struct Knob: View {
    @Binding var value: Float
    let label: String
    let color: Color
    var range: ClosedRange<Float> = Deck.eqRange

    @State private var dragStart: Float?

    private var fraction: Double {
        Double((value - range.lowerBound) / (range.upperBound - range.lowerBound))
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle().fill(Color.white.opacity(0.08))
                Circle().trim(from: 0, to: 0.75)
                    .stroke(Color.white.opacity(0.18), lineWidth: 3)
                    .rotationEffect(.degrees(135))
                Circle().trim(from: 0, to: 0.75 * fraction)
                    .stroke(color, lineWidth: 3)
                    .rotationEffect(.degrees(135))
                Rectangle().fill(Color.white).frame(width: 2, height: 9)
                    .offset(y: -6)
                    .rotationEffect(.degrees(-135 + 270 * fraction))
            }
            .frame(width: 28, height: 28)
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
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .help("\(label) \(valueText) · 위아래로 끌어서 조절, 두 번 누르면 가운데")
    }

    private var valueText: String {
        if value <= range.lowerBound + 0.1 { return "끔" }
        return String(format: "%+.0f dB", value)
    }
}

/// 밀대(볼륨·크로스페이더): 누르거나 끌면 그 위치로, 두 번 누르면 처음 값으로.
struct Fader: View {
    @Binding var value: Float
    let range: ClosedRange<Float>
    let defaultValue: Float
    let axis: Axis
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let f = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            ZStack {
                if axis == .vertical {
                    RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.15))
                        .frame(width: 6)
                    RoundedRectangle(cornerRadius: 2).fill(tint)
                        .frame(width: 22, height: 8)
                        .position(x: geo.size.width / 2, y: (1 - f) * (geo.size.height - 8) + 4)
                } else {
                    RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.15))
                        .frame(height: 6)
                    Rectangle().fill(Color.white.opacity(0.35))
                        .frame(width: 1, height: geo.size.height)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    RoundedRectangle(cornerRadius: 2).fill(tint)
                        .frame(width: 12, height: geo.size.height)
                        .position(x: f * (geo.size.width - 12) + 6, y: geo.size.height / 2)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let frac: CGFloat = axis == .vertical
                    ? 1 - (g.location.y - 4) / max(1, geo.size.height - 8)
                    : (g.location.x - 6) / max(1, geo.size.width - 12)
                let clamped = Float(min(max(frac, 0), 1))
                value = range.lowerBound + clamped * (range.upperBound - range.lowerBound)
            })
            .simultaneousGesture(TapGesture(count: 2).onEnded { value = defaultValue })
        }
    }
}
