import SwiftUI
import AppKit
import DJCore

/// 맥북 키보드 단축키.
/// 왼손 = 덱 A, 오른손 = 덱 B, 가운데 F·G·H = 크로스페이더.
/// 글자 대신 "키 자리"(keyCode)로 읽어서 한글 입력 상태에서도 똑같이 듣는다.
/// 글을 쓰는 칸(검색·유튜브 입력·메모)에 커서가 있으면 덱 단축키는 쉬고 글자가 그대로 써진다.
@MainActor
@Observable
final class KeyboardShortcuts {
    static let shared = KeyboardShortcuts()

    /// 단축키 안내 창을 띄울지
    var showHelp = false

    /// 덱·크로스페이더·패드 단축키를 쓸지. 끄면 타자를 쳐도 소리가 바뀌지 않는다(⌘ 조합은 그대로 들음).
    /// 다음에 켤 때도 이어지게 저장한다.
    var isEnabled: Bool = UserDefaults.standard.object(forKey: "keyboardShortcutsOn") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isEnabled, forKey: "keyboardShortcutsOn") }
    }

    /// 곡 목록 탭을 고르는 방법(곡 목록 화면이 넣어 줄 수 있음). 없으면 창 안 맥 기본 탭 묶음을 찾아 누른다.
    @ObservationIgnored var selectTab: ((Int) -> Void)?

    @ObservationIgnored private weak var mixer: Mixer?
    /// 효과음 샘플러(곡 목록 화면이 만들어 넣어 줌). ⌥1~⌥8 로 패드를 친다.
    @ObservationIgnored weak var sampler: Sampler?
    @ObservationIgnored private var monitor: Any?

    /// 템포 한 번 누를 때 바뀌는 양(%). Shift 를 같이 누르면 크게.
    static let tempoStep = 0.1
    static let tempoBigStep = 1.0
    /// 크로스페이더 한 번 누를 때 움직이는 양(-1…1 범위)
    static let faderStep: Float = 0.1

    func install(mixer: Mixer) {
        self.mixer = mixer
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                KeyboardShortcuts.shared.handle(event) ? nil : event
            }
        }
    }

    // MARK: 키 자리(맥 ANSI 자판 기준 keyCode)

    enum Key {
        static let n1: UInt16 = 18, n2: UInt16 = 19, n3: UInt16 = 20, n4: UInt16 = 21
        static let n5: UInt16 = 23, n6: UInt16 = 22
        static let n7: UInt16 = 26, n8: UInt16 = 28, n9: UInt16 = 25, n0: UInt16 = 29
        static let q: UInt16 = 12, w: UInt16 = 13, e: UInt16 = 14
        static let u: UInt16 = 32, i: UInt16 = 34, o: UInt16 = 31
        static let a: UInt16 = 0, s: UInt16 = 1, d: UInt16 = 2
        static let j: UInt16 = 38, k: UInt16 = 40, l: UInt16 = 37
        static let f: UInt16 = 3, g: UInt16 = 5, h: UInt16 = 4
        static let z: UInt16 = 6, x: UInt16 = 7
        static let m: UInt16 = 46, comma: UInt16 = 43
        static let slash: UInt16 = 44
    }

    /// 덱 하나에 딸린 키 묶음
    private struct DeckKeys {
        let hotCues: [UInt16]
        let loop, halve, double: UInt16
        let sync, tempoDown, tempoUp: UInt16
        let cue, play: UInt16
    }

    private let keysA = DeckKeys(hotCues: [Key.n1, Key.n2, Key.n3, Key.n4],
                                 loop: Key.q, halve: Key.w, double: Key.e,
                                 sync: Key.a, tempoDown: Key.s, tempoUp: Key.d,
                                 cue: Key.z, play: Key.x)
    private let keysB = DeckKeys(hotCues: [Key.n7, Key.n8, Key.n9, Key.n0],
                                 loop: Key.u, halve: Key.i, double: Key.o,
                                 sync: Key.j, tempoDown: Key.k, tempoUp: Key.l,
                                 cue: Key.m, play: Key.comma)

    /// 샘플러 패드 1~8 에 쓰는 숫자 키 자리(⌥ 와 함께)
    static let padKeys: [UInt16] = [Key.n1, Key.n2, Key.n3, Key.n4, Key.n5, Key.n6, Key.n7, Key.n8]

    // MARK: 처리

    /// 단축키로 처리했으면 true(그 키는 다른 곳으로 안 보냄)
    private func handle(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let code = event.keyCode

        // ⌘ 조합: ⌘1~⌘5 곡 목록 탭, ⌘/ 단축키 안내. 나머지 ⌘ 키는 맥 기본 동작(⌘Q 등)에 맡긴다.
        if mods.contains(.command) {
            guard !mods.contains(.control), !mods.contains(.option), !mods.contains(.shift) else { return false }
            if code == Key.slash { showHelp = true; return true }
            if let i = [Key.n1, Key.n2, Key.n3, Key.n4, Key.n5].firstIndex(of: code) {
                return Self.selectLibraryTab(i, in: event.window)
            }
            return false
        }
        if mods.contains(.control) { return false }
        // 단축키를 꺼 두면 덱·크로스페이더·패드 키는 듣지 않는다
        if !isEnabled { return false }

        // 글 쓰는 칸에 커서가 있거나, 안내 창·고치기 창이 떠 있으면 덱·패드 단축키는 쉰다
        if let window = event.window {
            if window.firstResponder is NSTextView { return false }
            if window.attachedSheet != nil || window.sheetParent != nil { return false }
        }

        // ⌥1~⌥8: 샘플러 패드 1~8 (누르고 있어도 한 번만)
        if mods.contains(.option) {
            guard !mods.contains(.shift),
                  let i = Self.padKeys.firstIndex(of: code),
                  let sampler else { return false }
            if !event.isARepeat { sampler.trigger(i) }
            return true
        }
        guard let mixer else { return false }
        let shift = mods.contains(.shift)
        let repeated = event.isARepeat

        // 크로스페이더: F 왼쪽(덱 A 쪽) · G 가운데 · H 오른쪽(덱 B 쪽). Shift 면 끝까지.
        switch code {
        case Key.f:
            mixer.crossfader = shift ? -1 : max(-1, mixer.crossfader - Self.faderStep)
            return true
        case Key.h:
            mixer.crossfader = shift ? 1 : min(1, mixer.crossfader + Self.faderStep)
            return true
        case Key.g:
            mixer.crossfader = 0
            return true
        default: break
        }

        for (deck, keys) in [(mixer.deckA, keysA), (mixer.deckB, keysB)] {
            if let i = keys.hotCues.firstIndex(of: code) {
                if repeated { return true }
                if shift { deck.clearHotCue(i) } else { mixer.hotCue(deck, i) }
                return true
            }
            switch code {
            case keys.tempoDown, keys.tempoUp:
                // 템포는 누르고 있으면 계속 움직인다
                let step = shift ? Self.tempoBigStep : Self.tempoStep
                let sign: Double = code == keys.tempoUp ? 1 : -1
                let next = ((deck.tempoPercent + sign * step) * 100).rounded() / 100
                mixer.setTempo(deck, percent: next)
                return true
            default: break
            }
            // 나머지는 누르고 있어도 한 번만
            let action: (() -> Void)?
            switch code {
            case keys.play: action = { mixer.togglePlay(deck) }
            case keys.cue: action = { deck.cue() }
            case keys.loop: action = { deck.toggleLoop() }
            case keys.halve: action = { deck.halveLoop() }
            case keys.double: action = { deck.doubleLoop() }
            case keys.sync: action = { mixer.toggleSync(deck) }
            default: action = nil
            }
            if let action {
                if !repeated { action() }
                return true
            }
        }
        return false
    }

    /// 곡 목록 탭(내 음악·유튜브 찾기·구할 곡 메모·자동 믹스)을 순서대로 고른다.
    /// 곡 목록 화면은 고치지 않고, 창 안의 탭 단추 묶음("내 음악"이 든 것)을 찾아 누른다.
    @discardableResult
    static func selectLibraryTab(_ index: Int, in window: NSWindow?) -> Bool {
        if let select = shared.selectTab { select(index); return true }
        guard let root = (window ?? NSApp.mainWindow ?? NSApp.keyWindow)?.contentView,
              let seg = findTabControl(in: root),
              index < seg.segmentCount else { return false }
        seg.selectedSegment = index
        if let action = seg.action { NSApp.sendAction(action, to: seg.target, from: seg) }
        return true
    }

    private static func findTabControl(in view: NSView) -> NSSegmentedControl? {
        if let seg = view as? NSSegmentedControl,
           (0..<seg.segmentCount).contains(where: { seg.label(forSegment: $0) == "내 음악" }) {
            return seg
        }
        for sub in view.subviews {
            if let found = findTabControl(in: sub) { return found }
        }
        return nil
    }
}

// MARK: 화면에 붙이기

extension View {
    /// 단축키를 켜고 안내 창을 단다. 켜기/끄기·안내 단추는 믹서 판 위쪽(ShortcutControls)에 있다
    func djKeyboardShortcuts(mixer: Mixer) -> some View {
        modifier(KeyboardShortcutsModifier(mixer: mixer))
    }
}

private struct KeyboardShortcutsModifier: ViewModifier {
    let mixer: Mixer
    @Bindable private var center = KeyboardShortcuts.shared

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $center.showHelp) { ShortcutHelpView() }
            .onAppear { KeyboardShortcuts.shared.install(mixer: mixer) }
    }
}

/// 믹서 판 위쪽의 단축키 켜기/끄기 단추와 안내 단추. 파형을 가리지 않는다
struct ShortcutControls: View {
    @Bindable private var center = KeyboardShortcuts.shared

    var body: some View {
        HStack(spacing: 4) {
            Button {
                center.isEnabled.toggle()
            } label: {
                Label(center.isEnabled ? "단축키 켬" : "단축키 끔", systemImage: "keyboard")
            }
            .buttonStyle(DJButtonStyle(isOn: center.isEnabled, tint: Theme.text, small: true))
            .help(center.isEnabled
                  ? "키보드 단축키가 켜져 있어요. 타자를 치면 재생·크로스페이더가 움직일 수 있어요. 누르면 꺼요"
                  : "키보드 단축키가 꺼져 있어요. 타자를 쳐도 소리가 바뀌지 않아요. 누르면 켜요")
            Button {
                center.showHelp = true
            } label: {
                Image(systemName: "questionmark")
            }
            .buttonStyle(DJButtonStyle(small: true))
            .help("키보드 단축키 안내를 열어요 (⌘/)")
        }
    }
}

// MARK: 안내 창

/// 단축키 표. 앱의 [단축키] 단추, 도움말 메뉴, ⌘/ 로 연다.
struct ShortcutHelpView: View {
    @Environment(\.dismiss) private var dismiss

    /// (하는 일, 덱 A 키, 덱 B 키)
    private let deckRows: [(String, String, String)] = [
        ("재생 / 일시정지", "X", ","),
        ("큐 (재생 중: 큐로 돌아가 멈춤 · 멈춤: 그 자리를 큐로)", "Z", "M"),
        ("핫큐 1 · 2 · 3 · 4 (비었으면 저장, 있으면 그곳으로)", "1 2 3 4", "7 8 9 0"),
        ("핫큐 지우기", "Shift + 1~4", "Shift + 7~0"),
        ("루프 켜기 / 끄기", "Q", "U"),
        ("루프 반으로 (÷2)", "W", "I"),
        ("루프 두 배로 (×2)", "E", "O"),
        ("싱크 켜기 / 끄기", "A", "J"),
        ("템포 내리기 (0.1%, Shift 는 1%)", "S", "K"),
        ("템포 올리기 (0.1%, Shift 는 1%)", "D", "L"),
    ]

    private let otherRows: [(String, String)] = [
        ("크로스페이더 덱 A 쪽으로 한 칸", "F"),
        ("크로스페이더 가운데로", "G"),
        ("크로스페이더 덱 B 쪽으로 한 칸", "H"),
        ("크로스페이더 끝까지 (A 쪽 / B 쪽)", "Shift + F / Shift + H"),
        ("샘플러 패드 1~8 치기 (곡 목록 위 패드 줄과 같은 순서)", "⌥1 ~ ⌥8"),
        ("곡 목록 탭: 내 음악 · 유튜브 찾기 · 구할 곡 메모 · 자동 믹스 · 샘플러", "⌘1 ~ ⌘5"),
        ("이 안내 열기 (단축키를 꺼 둬도 들어요)", "⌘/"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("라노DJ 키보드 단축키", systemImage: "keyboard")
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text)
                Spacer()
                Button("닫기") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(DJButtonStyle(small: true))
            }
            Text("왼손은 덱 A, 오른손은 덱 B, 가운데 F·G·H 는 크로스페이더, ⌥(option)+숫자는 효과음 패드예요. 한글 입력 상태여도 똑같이 들어요. 검색 칸처럼 글을 쓰는 칸에 커서가 있으면 덱·패드 단축키는 쉬어요(칸 밖을 한 번 누르면 다시 들어요). 믹서 위 [단축키 켬] 단추를 누르면 단축키를 통째로 끌 수 있어요. 덱 단추에 마우스를 올려도 단축키가 보여요. 박 맞춤·키락·처음으로는 단축키가 없어요.")
                .font(.system(size: 12)).foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 7) {
                GridRow {
                    Text("덱").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.sub)
                    DeckBadgeText(text: "덱 A", color: DeckColor.a)
                    DeckBadgeText(text: "덱 B", color: DeckColor.b)
                }
                Divider().gridCellColumns(3)
                ForEach(deckRows, id: \.0) { row in
                    GridRow {
                        Text(row.0).font(.system(size: 12)).foregroundStyle(Theme.text)
                        KeyCap(text: row.1)
                        KeyCap(text: row.2)
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.well))

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 7) {
                GridRow {
                    Text("믹서 · 화면").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.sub)
                    Text("")
                }
                Divider().gridCellColumns(2)
                ForEach(otherRows, id: \.0) { row in
                    GridRow {
                        Text(row.0).font(.system(size: 12)).foregroundStyle(Theme.text)
                        KeyCap(text: row.1)
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.well))
        }
        .padding(20)
        .frame(width: 620)
        .background(Theme.background)
        .preferredColorScheme(.dark)
    }
}

private struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(Theme.mono(12).weight(.semibold))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.buttonTop))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.buttonBorder))
    }
}

private struct DeckBadgeText: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.system(size: 11, weight: .heavy))
            .foregroundStyle(Theme.background)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 3).fill(color))
    }
}
