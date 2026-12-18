import SwiftUI

/// 가운데 믹서 칸. 이번 단계에서는 틀만 있고, 다음 단계에서 EQ·볼륨·크로스페이더가 움직이게 된다.
struct MixerView: View {
    var body: some View {
        VStack(spacing: 10) {
            Text("믹서").font(.headline)
            HStack(alignment: .top, spacing: 18) {
                channel("A", color: DeckColor.a)
                channel("B", color: DeckColor.b)
            }
            Spacer(minLength: 0)
            VStack(spacing: 2) {
                Text("크로스페이더").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("A").font(.caption).foregroundStyle(DeckColor.a)
                    Slider(value: .constant(0), in: -1...1)
                    Text("B").font(.caption).foregroundStyle(DeckColor.b)
                }
            }
        }
        .disabled(true)
        .help("믹서는 다음 단계에서 들어가요")
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12)))
        )
    }

    private func channel(_ name: String, color: Color) -> some View {
        VStack(spacing: 6) {
            Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(color)
            ForEach(["고음", "중음", "저음"], id: \.self) { band in
                VStack(spacing: 1) {
                    Circle().stroke(Color.white.opacity(0.35), lineWidth: 2).frame(width: 22, height: 22)
                    Text(band).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Text("볼륨").font(.caption2).foregroundStyle(.secondary)
            RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.15)).frame(width: 8, height: 60)
                .overlay(alignment: .top) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.6)).frame(width: 18, height: 6)
                }
        }
    }
}
