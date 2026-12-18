import SwiftUI

/// A안 "프로 장비 느낌" 화면 색·모양 모음 (시안: A-프로장비.html)
enum Theme {
    static let background = Color(hex: 0x0B0C0E)
    static let panelTop = Color(hex: 0x1A1C20)
    static let panelBottom = Color(hex: 0x141619)
    static let border = Color(hex: 0x272A30)
    /// 파형·표가 놓이는 깊은 바탕
    static let well = Color(hex: 0x060708)
    static let text = Color(hex: 0xECEEF1)
    static let sub = Color(hex: 0x868C96)

    static let buttonTop = Color(hex: 0x2A2D33)
    static let buttonBottom = Color(hex: 0x202328)
    static let buttonBorder = Color(hex: 0x353941)
    static let track = Color(hex: 0x08090A)

    static let play = Color(hex: 0x3DDC84)
    static let cue = Color(hex: 0xFF9F1A)
    static let remaining = Color(hex: 0xFF5A5A)
    static let ok = Color(hex: 0x3DDC84)
    static let warn = Color(hex: 0xFFB340)
    static let danger = Color(hex: 0xFF5A5A)

    /// 파형 3색: 저음 파랑 · 중음 주황 · 고음 흰색
    static let waveLow = Color(hex: 0x2A6CFF)
    static let waveMid = Color(hex: 0xFF9A3C)
    static let waveHigh = Color(hex: 0xF4F6FA)

    static let numberFont = Font.system(.body, design: .monospaced)
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// 덱·믹서·곡 목록 판: 위가 살짝 밝은 어두운 판, 가는 테두리, 윗변 빛
struct DJPanel: ViewModifier {
    var highlight: Color? = nil

    func body(content: Content) -> some View {
        content.background(
            RoundedRectangle(cornerRadius: 10)
                .fill(LinearGradient(colors: [Theme.panelTop, Theme.panelBottom], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(highlight ?? Theme.border, lineWidth: highlight == nil ? 1 : 2))
                .overlay(alignment: .top) {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.07), .clear],
                                                     startPoint: .top, endPoint: .center), lineWidth: 1)
                }
        )
    }
}

extension View {
    func djPanel(highlight: Color? = nil) -> some View { modifier(DJPanel(highlight: highlight)) }

    /// 입력 칸: 깊은 홈 바탕에 가는 테두리 (textFieldStyle(.plain) 과 함께 쓴다)
    func djField() -> some View {
        font(.system(size: 12))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
    }

    /// 목록(List) 바탕: 곡 목록 표와 같은 깊은 홈
    func djListWell() -> some View {
        listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.well.opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
    }

    /// 파형·표 바탕(깊은 홈)
    func djWell(cornerRadius: CGFloat = 6) -> some View {
        background(RoundedRectangle(cornerRadius: cornerRadius).fill(Theme.well))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Theme.border))
    }
}

/// 기기 단추 모양. 켜지면 색이 채워지고 은은하게 빛난다
struct DJButtonStyle: ButtonStyle {
    var isOn = false
    var tint: Color = Theme.text
    var small = false
    var minWidth: CGFloat? = nil
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .font(.system(size: small ? 11 : 12, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, small ? 8 : 10)
            .frame(minWidth: minWidth ?? (small ? 28 : 34), minHeight: small ? 22 : 28)
            .foregroundStyle(isOn ? Theme.background : Theme.text)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isOn
                          ? AnyShapeStyle(tint)
                          : AnyShapeStyle(LinearGradient(colors: pressed ? [Theme.buttonBottom, Theme.buttonTop]
                                                                         : [Theme.buttonTop, Theme.buttonBottom],
                                                         startPoint: .top, endPoint: .bottom)))
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(isOn ? tint : Theme.buttonBorder))
                    .shadow(color: isOn ? tint.opacity(0.45) : .black.opacity(0.5), radius: isOn ? 6 : 1, y: isOn ? 0 : 1)
            )
            .brightness(pressed ? -0.08 : 0)
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

/// 큰 둥근 CUE·재생 단추: 테두리 색 고리, 켜지면 그 색으로 채워 빛난다
struct RoundDeckButtonStyle: ButtonStyle {
    let color: Color
    var isOn = false
    var size: CGFloat = 52
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .heavy))
            .foregroundStyle(isOn ? Theme.background : color)
            .frame(width: size, height: size)
            .background(
                Circle()
                    .fill(isOn
                          ? AnyShapeStyle(color)
                          : AnyShapeStyle(RadialGradient(colors: [Color(hex: 0x2B2E34), Color(hex: 0x16181B)],
                                                         center: UnitPoint(x: 0.5, y: 0.35), startRadius: 0, endRadius: size * 0.6)))
                    .overlay(Circle().strokeBorder(color, lineWidth: 2))
                    .shadow(color: isOn ? color.opacity(0.55) : .black.opacity(0.6), radius: isOn ? 10 : 2, y: isOn ? 0 : 1)
            )
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Circle())
    }
}

/// "덱 A" 같은 색 딱지
struct DeckBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .heavy))
            .foregroundStyle(Theme.background)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(color))
    }
}

/// 작은 회색 칸 이름(핫큐·루프·템포)
struct RowLabel: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.sub)
            .frame(width: 30, alignment: .leading)
    }
}
