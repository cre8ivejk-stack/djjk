import SwiftUI
import DJCore

/// 덱 색깔 (A 파랑, B 주황)
enum DeckColor {
    static let a = Color(red: 0.25, green: 0.63, blue: 1.0)
    static let b = Color(red: 1.0, green: 0.54, blue: 0.25)
}

/// 핫큐 1~4 색 (분홍·초록·보라·하늘)
enum HotCueColor {
    static let all: [Color] = [
        Color(red: 1.0, green: 0.30, blue: 0.45),
        Color(red: 0.30, green: 0.85, blue: 0.40),
        Color(red: 0.68, green: 0.45, blue: 1.0),
        Color(red: 0.20, green: 0.85, blue: 0.90),
    ]
    static func of(_ i: Int) -> Color { all[i % all.count] }
}

/// 큐 위치(노랑)·루프(연두) 색
enum CueColor { static let main = Color(red: 1.0, green: 0.85, blue: 0.2) }
enum LoopColor { static let on = Color(red: 0.55, green: 0.85, blue: 0.25) }

/// 파형 위에 루프 구간·큐·핫큐 표시를 그린다. toX 는 곡 시각(초)을 가로 위치로 바꾸는 함수(화면 밖이면 nil)
@MainActor
private func drawMarkers(ctx: GraphicsContext, size: CGSize, deck: Deck, labels: Bool,
                         toX: (Double) -> CGFloat?) {
    if let loop = deck.loop {
        let x0 = toX(loop.start) ?? (loop.start < deck.currentTime ? 0 : size.width)
        let x1 = toX(loop.end) ?? (loop.end > deck.currentTime ? size.width : 0)
        if x1 > x0 {
            ctx.fill(Path(CGRect(x: x0, y: 0, width: x1 - x0, height: size.height)),
                     with: .color(LoopColor.on.opacity(0.22)))
            for x in [x0, x1] {
                ctx.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(LoopColor.on))
            }
        }
    }
    if deck.isLoaded, let x = toX(deck.cuePoint) {
        ctx.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(CueColor.main.opacity(0.9)))
        var tri = Path()
        tri.move(to: CGPoint(x: x - 5, y: size.height)); tri.addLine(to: CGPoint(x: x + 5, y: size.height))
        tri.addLine(to: CGPoint(x: x, y: size.height - 7)); tri.closeSubpath()
        ctx.fill(tri, with: .color(CueColor.main))
    }
    for (i, cue) in deck.hotCues.enumerated() {
        guard let cue, let x = toX(cue) else { continue }
        let c = HotCueColor.of(i)
        ctx.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(c))
        if labels {
            ctx.fill(Path(roundedRect: CGRect(x: x, y: 0, width: 14, height: 14), cornerRadius: 3), with: .color(c))
            ctx.draw(Text("\(i + 1)").font(.system(size: 10, weight: .bold)).foregroundColor(.black),
                     at: CGPoint(x: x + 7, y: 7))
        } else {
            ctx.fill(Path(CGRect(x: x - 3, y: 0, width: 6, height: 5)), with: .color(c))
        }
    }
}

/// 파형 한 칸 그리기 도우미: 저음(파랑)·중음(주황)·고음(흰색)을 겹쳐 그린다.
/// 갈래 정보가 없는 파형(예전 방식)은 덱 색 한 가지로 그린다.
private struct BandPainter {
    var low = Path(), mid = Path(), high = Path(), mono = Path()

    mutating func add(waveform: Waveform, from t0: Double, to t1: Double, x: CGFloat, width: CGFloat,
                      mid y: CGFloat, halfHeight: CGFloat) {
        if let b = waveform.bands(from: t0, to: t1) {
            // 고음은 원래 값이 작아서 조금 키워 보인다
            let hl = max(0.5, CGFloat(b.low) * halfHeight)
            let hm = CGFloat(min(1, b.mid * 1.05)) * halfHeight
            let hh = CGFloat(min(1, b.high * 1.6)) * halfHeight * 0.75
            low.addRect(CGRect(x: x, y: y - hl, width: width, height: hl * 2))
            if hm > 0.5 { mid.addRect(CGRect(x: x, y: y - hm, width: width, height: hm * 2)) }
            if hh > 0.5 { high.addRect(CGRect(x: x, y: y - hh, width: width, height: hh * 2)) }
        } else if let p = waveform.peak(from: t0, to: t1) {
            let h = max(0.5, CGFloat(p) * halfHeight)
            mono.addRect(CGRect(x: x, y: y - h, width: width, height: h * 2))
        }
    }

    func fill(_ ctx: GraphicsContext, monoColor: Color, opacity: Double) {
        ctx.fill(mono, with: .color(monoColor.opacity(opacity)))
        ctx.fill(low, with: .color(Theme.waveLow.opacity(opacity)))
        ctx.fill(mid, with: .color(Theme.waveMid.opacity(opacity)))
        ctx.fill(high, with: .color(Theme.waveHigh.opacity(opacity)))
    }
}

/// 맨 위 확대 파형 한 줄: 지금 재생 위치를 가운데 두고 앞뒤 몇 초를 보여 준다.
struct ZoomWaveformLane: View {
    let deck: Deck?
    let label: String
    let color: Color
    var windowSeconds: Double = 8

    var body: some View {
        ZStack(alignment: .topLeading) {
            Theme.well
            if let deck, let wf = deck.waveform {
                // 템포를 바꾸면 그만큼 곡 시간을 더(덜) 보여 줘서, 두 덱의 박 간격이 화면에서 실제 들리는 대로 보이게
                let window = windowSeconds * deck.playbackRate
                Canvas { ctx, size in
                    drawZoom(ctx: ctx, size: size, waveform: wf, center: deck.currentTime, window: window)
                    if let grid = deck.beatGrid {
                        drawBeats(ctx: ctx, size: size, grid: grid, center: deck.currentTime, window: window)
                    }
                    let start = deck.currentTime - window / 2
                    drawMarkers(ctx: ctx, size: size, deck: deck, labels: true) { t in
                        let x = CGFloat((t - start) / window) * size.width
                        return (x >= -2 && x <= size.width + 2) ? x : nil
                    }
                }
            }
            // 가운데 세로선 = 지금 재생 위치
            GeometryReader { geo in
                Rectangle().fill(Color.white)
                    .frame(width: 2)
                    .shadow(color: .white.opacity(0.7), radius: 3)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    .frame(height: geo.size.height)
            }
            HStack(spacing: 7) {
                Text(label.replacingOccurrences(of: "덱 ", with: ""))
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(Theme.background)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 3).fill(color))
                Text(statusText).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text)
                if let deck, deck.isLoaded, let bpm = deck.currentBPM {
                    Text(String(format: "%.2f BPM", bpm) + (deck.isSyncOn ? " · 싱크" : ""))
                        .font(Theme.mono(11)).foregroundStyle(Theme.sub)
                }
            }
            .help(deck?.title ?? "")
            .padding(.horizontal, 5).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.well.opacity(0.7)))
            .padding(4)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
        .help("\(label) 확대 파형: 가운데 흰 선이 지금 들리는 자리예요. 세로 줄은 박, 밝은 줄은 마디 첫 박이에요")
    }

    private var statusText: String {
        guard let deck else { return "다음 단계에서 열려요" }
        if !deck.isLoaded { return "\(label)가 비어 있어요 · 아래 곡 목록에서 곡을 두 번 누르거나 덱으로 끌어 놓으세요" }
        if deck.isAnalyzing { return "파형 만드는 중…" }
        return deck.title ?? ""
    }

    /// 박 위치마다 가는 세로선, 마디 첫 박(4박마다)은 조금 더 밝게
    private func drawBeats(ctx: GraphicsContext, size: CGSize, grid: BeatGrid, center: Double, window: Double) {
        let start = center - window / 2
        var beats = Path(), bars = Path()
        for t in grid.beats(from: start, to: start + window) where t >= 0 {
            let x = CGFloat((t - start) / window) * size.width
            let index = Int(((t - grid.firstBeat) / grid.beatLength).rounded())
            let isBar = ((index % 4) + 4) % 4 == 0
            if isBar {
                bars.addRect(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height))
            } else {
                beats.addRect(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height))
            }
        }
        ctx.fill(beats, with: .color(Color.white.opacity(0.13)))
        ctx.fill(bars, with: .color(Color.white.opacity(0.35)))
    }

    private func drawZoom(ctx: GraphicsContext, size: CGSize, waveform: Waveform, center: Double, window: Double) {
        let width = Int(size.width)
        guard width > 0 else { return }
        let start = center - window / 2
        let secPerPixel = window / Double(width)
        let mid = size.height / 2
        var past = BandPainter(), future = BandPainter()
        for x in 0..<width {
            let t = start + Double(x) * secPerPixel
            if t < center {
                past.add(waveform: waveform, from: t, to: t + secPerPixel, x: CGFloat(x), width: 1,
                         mid: mid, halfHeight: size.height / 2 - 2)
            } else {
                future.add(waveform: waveform, from: t, to: t + secPerPixel, x: CGFloat(x), width: 1,
                           mid: mid, halfHeight: size.height / 2 - 2)
            }
        }
        past.fill(ctx, monoColor: color, opacity: 0.45)
        future.fill(ctx, monoColor: color, opacity: 1)
    }
}

/// 덱 안의 곡 전체 파형 한 줄. 누르거나 끌면 그 위치로 이동.
struct OverviewWaveform: View {
    let deck: Deck
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Theme.well
                if let wf = deck.waveform {
                    Canvas { ctx, size in
                        drawOverview(ctx: ctx, size: size, waveform: wf)
                        let d = deck.duration
                        drawMarkers(ctx: ctx, size: size, deck: deck, labels: false) { t in
                            d > 0 ? CGFloat(t / d) * size.width : nil
                        }
                    }
                } else {
                    Text(deck.isAnalyzing ? "파형 만드는 중…" : (deck.isLoaded ? "" : "전체 파형 (곡을 올리면 보여요)"))
                        .font(.system(size: 11)).foregroundStyle(Theme.sub).padding(.leading, 8)
                }
                if deck.duration > 0 {
                    Rectangle().fill(Color.white)
                        .frame(width: 2)
                        .shadow(color: .white.opacity(0.7), radius: 2)
                        .offset(x: CGFloat(deck.currentTime / deck.duration) * geo.size.width - 1)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                guard deck.duration > 0, geo.size.width > 0 else { return }
                let fraction = min(max(0, v.location.x / geo.size.width), 1)
                deck.seek(to: fraction * deck.duration)
            })
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
        .help("곡 전체 파형: 누르거나 끌면 그 위치로 바로 이동해요(재생 중이어도 이동해요)")
    }

    private func drawOverview(ctx: GraphicsContext, size: CGSize, waveform: Waveform) {
        let width = Int(size.width)
        guard width > 0, waveform.duration > 0 else { return }
        let secPerPixel = waveform.duration / Double(width)
        let mid = size.height / 2
        let playedX = deck.duration > 0 ? CGFloat(deck.currentTime / deck.duration) * size.width : 0
        var played = BandPainter(), rest = BandPainter()
        for x in 0..<width {
            let t = Double(x) * secPerPixel
            if CGFloat(x) < playedX {
                played.add(waveform: waveform, from: t, to: t + secPerPixel, x: CGFloat(x), width: 1,
                           mid: mid, halfHeight: size.height / 2 - 1)
            } else {
                rest.add(waveform: waveform, from: t, to: t + secPerPixel, x: CGFloat(x), width: 1,
                         mid: mid, halfHeight: size.height / 2 - 1)
            }
        }
        played.fill(ctx, monoColor: color, opacity: 0.35)
        rest.fill(ctx, monoColor: color, opacity: 1)
    }
}
