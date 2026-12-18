import SwiftUI
import AppKit
import UniformTypeIdentifiers
import DJCore

/// 패드 8개의 색
enum SamplerColor {
    static let all: [Color] = [
        Color(hex: 0xFF5A5A), Color(hex: 0xFF9F1A), Color(hex: 0xFFD23F), Color(hex: 0x3DDC84),
        Color(hex: 0x2EC4E6), Color(hex: 0x4D7CFF), Color(hex: 0xA66CFF), Color(hex: 0xFF5FC8),
    ]
    static func of(_ i: Int) -> Color { all[i % all.count] }
}

/// 패드 이름 바꾸기·내 파일 넣기·오류 안내를 한곳에서 맡는다(큰 패드·작은 패드 줄 모두 같은 메뉴·같은 알림)
@MainActor
@Observable
final class PadEditor {
    let sampler: Sampler
    var renaming: Int?
    var nameDraft = ""
    var errorText: String?

    init(sampler: Sampler) { self.sampler = sampler }

    func startRename(_ i: Int) {
        nameDraft = sampler.pads[i].name
        renaming = i
    }

    func commitName() {
        if let i = renaming { sampler.rename(i, nameDraft) }
        renaming = nil
    }

    func chooseFile(_ i: Int) {
        let panel = NSOpenPanel()
        panel.title = "패드 \(i + 1)에 넣을 소리 파일 고르기"
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { assign(i, url) }
    }

    func assign(_ i: Int, _ url: URL) {
        do { try sampler.assignFile(i, url: url) }
        catch { errorText = samplerErrorText(error) }
    }
}

/// 패드 메뉴(오른쪽 클릭과 … 단추가 같은 항목)
struct PadMenuItems: View {
    let editor: PadEditor
    let index: Int

    var body: some View {
        let pad = editor.sampler.pads[index]
        Button("멈추기") { editor.sampler.stop(index) }
        Divider()
        Button("이름 바꾸기…") { editor.startRename(index) }
        Button("내 소리 파일 넣기…") { editor.chooseFile(index) }
        Button("기본 효과음으로 되돌리기 (\(pad.sound.name))") { editor.sampler.resetToDefault(index) }
            .disabled(!pad.isCustom)
    }
}

/// 이름 바꾸기 창과 오류 알림(맥 기본 알림창 대신 앱 안 알림 하나로)
private struct PadEditorSheets: ViewModifier {
    @Bindable var editor: PadEditor

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(get: { editor.renaming != nil }, set: { if !$0 { editor.renaming = nil } })) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("패드 \((editor.renaming ?? 0) + 1) 이름").font(.system(size: 13, weight: .bold))
                    TextField("이름", text: $editor.nameDraft).textFieldStyle(.plain).djField().frame(width: 240)
                        .onSubmit { editor.commitName() }
                    Text("작은 패드 줄에는 앞 4글자쯤 보여요").font(.system(size: 11)).foregroundStyle(Theme.sub)
                    HStack {
                        Spacer()
                        Button("취소") { editor.renaming = nil }.keyboardShortcut(.cancelAction)
                            .buttonStyle(DJButtonStyle(small: true))
                        Button("바꾸기") { editor.commitName() }.keyboardShortcut(.defaultAction)
                            .buttonStyle(DJButtonStyle(isOn: true, tint: Theme.text, small: true))
                    }
                }
                .padding(16)
                .background(Theme.background)
                .preferredColorScheme(.dark)
            }
            .alert("소리 파일을 넣지 못했어요", isPresented: Binding(get: { editor.errorText != nil },
                                                              set: { if !$0 { editor.errorText = nil } })) {
                Button("확인") { editor.errorText = nil }
            } message: { Text(editor.errorText ?? "") }
    }
}

extension View {
    func padEditorSheets(_ editor: PadEditor) -> some View { modifier(PadEditorSheets(editor: editor)) }
}

/// 패드 하나. 마우스를 누르는 순간 소리가 난다(떼기를 기다리지 않음).
/// 오른쪽 클릭: 멈추기·이름 바꾸기·내 파일 넣기·기본 효과음으로. 큰 패드는 소리 파일을 끌어다 놓아도 들어간다.
struct SamplerPadButton: View {
    let editor: PadEditor
    let index: Int
    var compact = false

    @State private var pressed = false
    @State private var dropTargeted = false

    private var sampler: Sampler { editor.sampler }

    var body: some View {
        let pad = sampler.pads[index]
        let color = SamplerColor.of(index)
        let lit = pad.isPlaying || pressed
        let base = ZStack {
            RoundedRectangle(cornerRadius: compact ? 4 : 8)
                .fill(lit ? AnyShapeStyle(color)
                          : AnyShapeStyle(LinearGradient(colors: [color.opacity(0.22), color.opacity(0.10)],
                                                         startPoint: .top, endPoint: .bottom)))
            RoundedRectangle(cornerRadius: compact ? 4 : 8)
                .strokeBorder(dropTargeted ? Theme.text : color, lineWidth: dropTargeted ? 2 : 1.2)
            if compact {
                // 작은 패드에도 짧은 이름을 넣어 무슨 소리인지 바로 보이게
                Text(pad.name)
                    .font(.system(size: 11, weight: .bold))
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .foregroundStyle(lit ? Theme.background : Theme.text)
                    .padding(.horizontal, 2)
            } else {
                VStack(spacing: 2) {
                    Text("⌥\(index + 1)").font(Theme.mono(11, .bold))
                        .foregroundStyle(lit ? Theme.background.opacity(0.7) : color.opacity(0.9))
                    Text(pad.name)
                        .font(.system(size: 12, weight: .bold))
                        .lineLimit(2).multilineTextAlignment(.center)
                        .foregroundStyle(lit ? Theme.background : Theme.text)
                    if pad.isCustom {
                        Image(systemName: "music.note").font(.system(size: 11))
                            .foregroundStyle(lit ? Theme.background.opacity(0.7) : Theme.sub)
                    }
                }
                .padding(4)
            }
        }
        .shadow(color: lit ? color.opacity(0.6) : .clear, radius: lit ? 8 : 0)
        .scaleEffect(pressed ? 0.96 : 1)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !pressed { pressed = true; sampler.trigger(index) }
                }
                .onEnded { _ in pressed = false }
        )
        .help(pad.problem ?? "누르면 \(pad.name) 소리가 나요 (키보드 ⌥\(index + 1)). 오른쪽 클릭으로 이름 바꾸기·내 파일 넣기")
        .contextMenu { PadMenuItems(editor: editor, index: index) }

        if compact {
            // 곡 목록 위 작은 패드 줄은 파일 놓기를 받지 않는다(곡을 덱으로 끌다 잘못 놓아도 패드 소리가 안 바뀌게)
            base
        } else {
            base.dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                editor.assign(index, url)
                return true
            } isTargeted: { dropTargeted = $0 }
        }
    }
}

/// 패드에 파일을 못 넣었을 때 보일 한국어 안내(시스템의 영어 오류 글은 보이지 않게)
func samplerErrorText(_ error: Error) -> String {
    if error is Sampler.SoundFileError { return error.localizedDescription }
    return "이 파일은 소리 파일로 읽을 수 없어요. wav·mp3·m4a 파일을 넣어 주세요"
}

/// 곡 목록 위쪽에 늘 보이는 작은 패드 줄(어느 탭에서든 바로 누를 수 있게)
struct SamplerStrip: View {
    let sampler: Sampler
    @State private var editor: PadEditor?

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 11)).foregroundStyle(Theme.sub)
                .help("효과음 샘플러: 패드를 누르거나 키보드 ⌥(option)+1~8 을 누르면 효과음이 믹스 위에 겹쳐 나요. '샘플러' 탭에서 바꿀 수 있어요")
            if let editor {
                ForEach(sampler.pads) { pad in
                    SamplerPadButton(editor: editor, index: pad.id, compact: true)
                        .frame(width: 40, height: 22)
                }
            }
            Button {
                sampler.stopAll()
            } label: {
                Image(systemName: "stop.fill").font(.system(size: 9))
            }
            .buttonStyle(DJButtonStyle(small: true, minWidth: 24))
            .help("효과음 모두 멈추기")
        }
        .onAppear { if editor == nil { editor = PadEditor(sampler: sampler) } }
        .modifier(OptionalPadSheets(editor: editor))
    }
}

private struct OptionalPadSheets: ViewModifier {
    let editor: PadEditor?
    func body(content: Content) -> some View {
        if let editor { content.padEditorSheets(editor) } else { content }
    }
}

/// 곡 목록의 '샘플러' 탭: 큰 패드 8개와 패드별 소리 크기·내 파일 넣기
struct SamplerView: View {
    let sampler: Sampler
    @State private var editor: PadEditor?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("패드를 누르거나 키보드 ⌥(option)+1~8 을 누르면 효과음이 처음부터 나와요. 덱·크로스페이더와 상관없이 믹스 위에 겹쳐 나요. 소리 파일을 패드에 끌어다 놓거나 [내 파일]로 바꿀 수 있어요.")
                    .font(.system(size: 11)).foregroundStyle(Theme.sub)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text("샘플러 소리").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.sub)
                Slider(value: Binding(get: { Double(sampler.masterVolume) },
                                      set: { sampler.setMasterVolume(Float($0)) }), in: 0...1)
                    .tint(Theme.text)
                    .frame(width: 110)
                Text("\(Int((sampler.masterVolume * 100).rounded()))")
                    .font(Theme.mono(11)).foregroundStyle(Theme.text).frame(width: 26, alignment: .trailing)
                Button("모두 멈춤") { sampler.stopAll() }
                    .buttonStyle(DJButtonStyle(small: true))
            }

            if let editor {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(sampler.pads) { pad in
                        padCard(pad, editor: editor)
                    }
                }
            }
        }
        .onAppear { if editor == nil { editor = PadEditor(sampler: sampler) } }
        .modifier(OptionalPadSheets(editor: editor))
    }

    private func padCard(_ pad: Sampler.Pad, editor: PadEditor) -> some View {
        VStack(spacing: 5) {
            SamplerPadButton(editor: editor, index: pad.id)
                .frame(maxWidth: .infinity)
                .frame(height: 62)
            HStack(spacing: 4) {
                Image(systemName: "speaker.fill").font(.system(size: 9)).foregroundStyle(Theme.sub)
                Slider(value: Binding(get: { Double(pad.volume) },
                                      set: { sampler.setVolume(pad.id, Float($0)) }), in: 0...1)
                    .controlSize(.mini)
                    .tint(SamplerColor.of(pad.id))
            }
            HStack(spacing: 3) {
                Button("내 파일") { editor.chooseFile(pad.id) }
                    .buttonStyle(DJButtonStyle(small: true, minWidth: 0))
                    .help("이 패드에 내 소리 파일(wav·mp3·m4a 등)을 넣어요. 앞 30초까지 써요")
                Menu {
                    PadMenuItems(editor: editor, index: pad.id)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 20)
                .help("이름 바꾸기·기본 효과음으로 되돌리기·멈추기")
            }
            Text(pad.problem == nil ? String(format: "%.1f초", pad.duration) : "파일 없음 · 기본음")
                .font(.system(size: 11))
                .foregroundStyle(pad.problem == nil ? Theme.sub : Theme.warn)
                .lineLimit(1)
                .help(pad.problem.map { "\($0)\n\(pad.customPath ?? "")" } ?? pad.customPath ?? "앱이 만든 기본 효과음")
        }
        .padding(6)
        .frame(maxWidth: .infinity)
        .djWell()
    }
}
