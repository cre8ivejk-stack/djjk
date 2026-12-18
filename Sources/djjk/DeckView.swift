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
            HStack {
                Text("덱 \(label)").font(.headline).foregroundStyle(color)
                Spacer()
                Button("파일 열기…") { openFile() }
                    .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(deck.title ?? "곡 없음")
                    .font(.title2.weight(.semibold)).lineLimit(1)
                Text(deck.artist?.isEmpty == false ? deck.artist! : " ")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }

            HStack(alignment: .firstTextBaseline, spacing: 14) {
                bpmBox
                Text("\(formatTime(deck.currentTime)) / \(formatTime(deck.duration))")
                    .font(.callout.monospacedDigit())
                Text("남은 시간 \(formatTime(deck.remainingTime))")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }

            OverviewWaveform(deck: deck, color: color).frame(height: 40)

            HStack(spacing: 6) {
                Button {
                    mixer.togglePlay(deck)
                } label: {
                    Label(deck.isPlaying ? "일시정지" : "재생",
                          systemImage: deck.isPlaying ? "pause.fill" : "play.fill")
                        .frame(minWidth: 70)
                }
                .disabled(!deck.isLoaded)
                Button {
                    deck.stop()
                } label: {
                    Label("정지", systemImage: "stop.fill")
                }
                .disabled(!deck.isLoaded)
                Button {
                    deck.cue()
                } label: {
                    Text("큐").frame(minWidth: 24)
                }
                .disabled(!deck.isLoaded)
                .help("재생 중에 누르면 큐 위치로 돌아가 멈춰요. 멈춰 있을 때 누르면 그 자리가 큐 위치가 돼요")
                toggleButton("싱크", isOn: deck.isSyncOn) { mixer.toggleSync(deck) }
                    .disabled(!canSync && !deck.isSyncOn)
                    .help(canSync || deck.isSyncOn
                          ? "다른 덱의 템포에 맞춰요. 둘 다 재생 중이면 박 위치까지 맞춰요. 켜 두면 다른 덱 템포를 계속 따라가요"
                          : "두 덱 모두 곡을 올리고 BPM 분석이 끝나야 쓸 수 있어요")
                toggleButton("키락", isOn: deck.keyLock) { deck.keyLock.toggle() }
                    .help("켜면 템포를 바꿔도 음 높이가 그대로예요")
                toggleButton("Q", isOn: deck.quantize) { deck.quantize.toggle() }
                    .help("퀀타이즈: 켜면 큐·핫큐·루프를 가장 가까운 박에 맞추고, 핫큐로 뛰어도 박이 어긋나지 않아요")
            }

            HStack(spacing: 6) {
                Text("핫큐").font(.caption).foregroundStyle(.secondary).frame(width: 28, alignment: .leading)
                ForEach(0..<Deck.hotCueCount, id: \.self) { i in hotCueButton(i) }
            }
            .controlSize(.small)
            .disabled(!deck.isLoaded)

            HStack(spacing: 4) {
                Text("루프").font(.caption).foregroundStyle(.secondary).frame(width: 28, alignment: .leading)
                ForEach(Deck.loopBeatChoices, id: \.self) { b in
                    let on = deck.loop.map { abs($0.beats - b) < 1e-9 } ?? false
                    toggleButton(beatLabel(b), isOn: on, tint: LoopColor.on) { deck.beatLoop(b) }
                        .help("\(beatLabel(b))박 루프. 다시 누르면 풀려요")
                }
                Button("÷2") { deck.halveLoop() }.help("루프 길이를 반으로")
                Button("×2") { deck.doubleLoop() }.help("루프 길이를 두 배로")
                toggleButton(deck.isLoopOn ? "루프 끄기" : "\(beatLabel(deck.loopBeats))박 루프",
                             isOn: deck.isLoopOn, tint: LoopColor.on) { deck.toggleLoop() }
                    .help(deck.isLoopOn ? "루프를 풀고 그대로 이어서 재생해요"
                                        : "지금 자리 바로 앞 박부터 \(beatLabel(deck.loopBeats))박을 되풀이해요")
            }
            .controlSize(.small)
            .disabled(!deck.isLoaded)

            HStack(spacing: 6) {
                Text("템포").font(.caption).foregroundStyle(.secondary)
                Slider(value: Binding(get: { deck.tempoPercent },
                                      set: { mixer.setTempo(deck, percent: ($0 * 100).rounded() / 100) }),
                       in: -deck.tempoRange...deck.tempoRange)
                    .help("왼쪽은 느리게, 오른쪽은 빠르게. 직접 움직이면 싱크가 꺼져요")
                Text(String(format: "%+.2f%%", deck.tempoPercent))
                    .font(.caption.monospacedDigit())
                    .frame(width: 52, alignment: .trailing)
                Button("0") { mixer.setTempo(deck, percent: 0) }
                    .controlSize(.small)
                    .help("템포를 원래 속도로")
                Menu("±\(Int(deck.tempoRange))%") {
                    ForEach(Deck.tempoRanges, id: \.self) { r in
                        Button("±\(Int(r))%") { deck.tempoRange = r }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("템포 밀대 범위")
            }
            .disabled(!deck.isLoaded)

            if let msg = deck.errorMessage {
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
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(deck.currentBPM.map { String(format: "%.2f", $0) } ?? "–")
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(deck.isSyncOn ? color : .primary)
                Text("BPM").font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                if deck.isAnalyzingBPM {
                    Text("분석 중…").font(.caption2).foregroundStyle(.secondary)
                } else if let bpm = deck.bpm {
                    Text(String(format: "원래 %.2f", bpm)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    Button("÷2") { deck.halveBPM() }.help("분석한 BPM 이 실제의 두 배일 때 눌러요")
                    Button("×2") { deck.doubleBPM() }.help("분석한 BPM 이 실제의 절반일 때 눌러요")
                } else if deck.isLoaded {
                    Text("박자를 못 찾았어요").font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text(" ").font(.caption2)
                }
            }
            .buttonStyle(.borderless)
            .font(.caption2)
        }
        .frame(minWidth: 96, alignment: .leading)
    }

    /// 켜짐/꺼짐이 보이는 단추
    @ViewBuilder
    private func toggleButton(_ title: String, isOn: Bool, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        if isOn {
            Button(title, action: action).buttonStyle(.borderedProminent).tint(tint ?? color)
        } else {
            Button(title, action: action)
        }
    }

    /// 핫큐 단추: 비어 있으면 회색, 저장돼 있으면 핫큐 색. Shift 를 누른 채 누르거나 오른쪽 클릭 메뉴로 지운다
    @ViewBuilder
    private func hotCueButton(_ i: Int) -> some View {
        let isSet = deck.hotCues[i] != nil
        let action = {
            if NSEvent.modifierFlags.contains(.shift) { deck.clearHotCue(i) } else { mixer.hotCue(deck, i) }
        }
        Group {
            if isSet {
                Button(action: action) { Text("\(i + 1)").frame(width: 40) }
                    .buttonStyle(.borderedProminent).tint(HotCueColor.of(i))
            } else {
                Button(action: action) { Text("\(i + 1)").frame(width: 40) }
            }
        }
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

    private func openFile() {
        let panel = NSOpenPanel()
        panel.title = "덱 \(label)에 올릴 음악 파일 고르기"
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            deck.load(url: url)
        }
    }
}
