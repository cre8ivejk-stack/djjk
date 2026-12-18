import AVFoundation
import Accelerate

/// 곡의 박자 격자: 템포(BPM)와 첫 박의 위치. 박 간격이 곡 내내 같다고 본다(전자음악 기준).
public struct BeatGrid: Sendable, Equatable, Hashable {
    public var bpm: Double
    /// 첫 박의 시각(초). 0 ≤ firstBeat < beatLength
    public var firstBeat: Double

    public init(bpm: Double, firstBeat: Double) {
        self.bpm = bpm
        let len = 60 / bpm
        var f = firstBeat.truncatingRemainder(dividingBy: len)
        if f < 0 { f += len }
        self.firstBeat = f
    }

    /// 한 박의 길이(초, 원래 속도 기준)
    public var beatLength: Double { 60 / bpm }

    /// 시각 t 가 박 안 어디쯤인지(0 이상 1 미만, 0 = 박 위)
    public func phase(at t: Double) -> Double {
        let x = (t - firstBeat) / beatLength
        let p = x - x.rounded(.down)
        return p >= 1 - 1e-9 ? 0 : p
    }

    /// [from, to] 구간 안의 박 시각들
    public func beats(from: Double, to: Double) -> [Double] {
        guard to >= from else { return [] }
        let first = ((from - firstBeat) / beatLength).rounded(.up)
        let last = ((to - firstBeat) / beatLength).rounded(.down)
        guard last >= first, last - first < 10_000 else { return [] }
        return stride(from: first, through: last, by: 1).map { firstBeat + $0 * beatLength }
    }

    /// 템포를 두 배로(분석이 절반으로 잡았을 때 바로잡기)
    public func doubled() -> BeatGrid { BeatGrid(bpm: bpm * 2, firstBeat: firstBeat) }
    /// 템포를 절반으로(분석이 두 배로 잡았을 때 바로잡기)
    public func halved() -> BeatGrid { BeatGrid(bpm: bpm / 2, firstBeat: firstBeat) }
}

/// BPM(템포)과 첫 박 위치를 자동으로 찾는다.
/// 방법: 소리가 갑자기 커지는 순간(타격)을 잡아 타격 곡선을 만들고,
/// ① 자기 상관으로 대략의 박 간격을 찾은 뒤 ② 그 근처 템포를 0.01 BPM 단위로 바꿔 보며
/// 곡 전체의 타격이 박 위에 가장 잘 모이는 템포와 위치를 고른다.
public enum BPMAnalyzer {
    static let frameSize = 1024
    static let hop = 512
    /// 찾는 템포 범위
    public static let searchRange: ClosedRange<Double> = 60...200

    /// 음악 파일을 읽어 박자 격자를 만든다. 오래 걸리므로 백그라운드에서 부른다. 박자를 못 찾으면 nil.
    public static func analyze(url: URL) throws -> BeatGrid? {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let channels = Int(format.channelCount)
        let chunk: AVAudioFrameCount = 1 << 16
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return nil }
        var mono: [Float] = []
        mono.reserveCapacity(Int(file.length))
        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: chunk)
            let n = Int(buffer.frameLength)
            if n == 0 { break }
            guard let data = buffer.floatChannelData else { break }
            let scale = 1 / Float(max(1, channels))
            for f in 0..<n {
                var v: Float = 0
                for c in 0..<channels { v += data[c][f] }
                mono.append(v * scale)
            }
        }
        return analyze(samples: mono, sampleRate: format.sampleRate)
    }

    /// 한 줄(모노) 소리 자료로 박자 격자를 만든다.
    public static func analyze(samples: [Float], sampleRate: Double) -> BeatGrid? {
        let lowBins = max(2, Int((180 / (sampleRate / Double(frameSize))).rounded()))
        let (env, lowEnv) = onsetEnvelopes(samples: samples, lowBins: lowBins)
        let fps = sampleRate / Double(hop)
        guard env.count > Int(fps * 4) else { return nil }   // 4초보다 짧으면 못 찾음

        guard let coarse = coarseBPM(env: env, fps: fps) else { return nil }

        // 대략의 템포 ±4% 안을 0.01 BPM 단위로 훑어 박이 가장 또렷하게 모이는 템포를 고른다
        var best = (bpm: coarse, score: -Float.infinity, phase: 0.0)
        var bpm = coarse * 0.96
        while bpm <= coarse * 1.04 {
            let r = phaseHistogram(env: env, period: 60 * fps / bpm)
            if r.score > best.score { best = (bpm, r.score, r.phase) }
            bpm += 0.01
        }
        // 정수 템포에 아주 가까우면 정수로(대부분의 댄스곡은 정수 BPM)
        let rounded = best.bpm.rounded()
        if abs(best.bpm - rounded) < 0.06 {
            let r = phaseHistogram(env: env, period: 60 * fps / rounded)
            if r.score >= best.score * 0.97 { best = (rounded, r.score, r.phase) }
        }
        let period = 60 * fps / best.bpm
        // 박 위치는 저음(북) 타격으로 정한다. 하이햇처럼 박 사이에 오는 소리에 끌려가지 않게.
        // 저음 타격이 거의 없는 곡이면 전체 타격으로.
        let lowTotal = lowEnv.reduce(0, +), total = env.reduce(0, +)
        if lowTotal > total * 0.02 {
            best.phase = phaseHistogram(env: lowEnv, period: period).phase
        }
        // 타격 곡선의 칸 n 은 대략 소리 n×hop + frameSize/2 지점의 변화를 나타낸다
        let offset = Double(frameSize / 2 - hop / 2) / sampleRate
        let firstBeat = best.phase * period / fps + offset
        let bpmOut = (best.bpm * 100).rounded() / 100
        return BeatGrid(bpm: bpmOut, firstBeat: firstBeat)
    }

    /// 타격 곡선(스펙트럼 변화량) 두 개: 전체 대역, 저음 대역(lowBins 칸까지). 칸 하나 = hop 개 표본.
    static func onsetEnvelopes(samples: [Float], lowBins: Int) -> (all: [Float], low: [Float]) {
        let n = frameSize, half = n / 2
        guard samples.count >= n else { return ([], []) }
        let frames = (samples.count - n) / hop + 1
        let log2n = vDSP_Length(10)
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return ([], []) }
        defer { vDSP_destroy_fftsetup(setup) }

        var window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        var buf = [Float](repeating: 0, count: n)
        var re = [Float](repeating: 0, count: half)
        var im = [Float](repeating: 0, count: half)
        var mags = [Float](repeating: 0, count: half)
        var prev = [Float](repeating: 0, count: half)
        var flux = [Float](repeating: 0, count: frames)
        var lowFlux = [Float](repeating: 0, count: frames)
        let lowEnd = min(half, lowBins + 1)

        samples.withUnsafeBufferPointer { sp in
            re.withUnsafeMutableBufferPointer { rp in
                im.withUnsafeMutableBufferPointer { ip in
                    var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    for f in 0..<frames {
                        vDSP_vmul(sp.baseAddress! + f * hop, 1, window, 1, &buf, 1, vDSP_Length(n))
                        buf.withUnsafeBufferPointer { bp in
                            bp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                                vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                            }
                        }
                        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                        ip[0] = 0   // 맨 끝 주파수가 들어 있는 자리라 비운다
                        vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(half))
                        var sum: Float = 0
                        var low: Float = 0
                        for k in 1..<half {
                            let m = log1pf(sqrtf(mags[k]))
                            let d = m - prev[k]
                            if d > 0 {
                                sum += d
                                if k < lowEnd { low += d }
                            }
                            prev[k] = m
                        }
                        flux[f] = f == 0 ? 0 : sum
                        lowFlux[f] = f == 0 ? 0 : low
                    }
                }
            }
        }
        return (removeLocalMean(flux), removeLocalMean(lowFlux))
    }

    /// 주변 평균을 빼서 타격만 남긴다(약 0.25초 창)
    static func removeLocalMean(_ flux: [Float]) -> [Float] {
        let frames = flux.count
        let w = 10
        var prefix = [Float](repeating: 0, count: frames + 1)
        for i in 0..<frames { prefix[i + 1] = prefix[i] + flux[i] }
        var env = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            let lo = max(0, i - w), hi = min(frames, i + w + 1)
            let mean = (prefix[hi] - prefix[lo]) / Float(hi - lo)
            env[i] = max(0, flux[i] - mean)
        }
        return env
    }

    /// 자기 상관으로 대략의 템포를 찾는다. 120 BPM 근처를 조금 더 믿는다(반·두 배 헷갈림 줄이기).
    static func coarseBPM(env: [Float], fps: Double) -> Double? {
        let minLag = max(2, Int((60 * fps / searchRange.upperBound).rounded(.down)))
        let maxLag = Int((60 * fps / searchRange.lowerBound).rounded(.up))
        guard env.count > maxLag * 2 + 2 else { return nil }
        var ac = [Float](repeating: 0, count: maxLag + 2)
        env.withUnsafeBufferPointer { p in
            for lag in (minLag - 1)...(maxLag + 1) {
                var dot: Float = 0
                let len = env.count - lag
                vDSP_dotpr(p.baseAddress!, 1, p.baseAddress! + lag, 1, &dot, vDSP_Length(len))
                ac[lag] = dot / Float(len)
            }
        }
        func weight(_ lag: Double) -> Double {
            let bpm = 60 * fps / lag
            let o = log2(bpm / 120)
            return exp(-0.5 * o * o / (0.9 * 0.9))
        }
        var bestLag = -1
        var bestScore = 0.0
        for lag in minLag...maxLag {
            // 봉우리만 본다
            guard ac[lag] >= ac[lag - 1], ac[lag] >= ac[lag + 1] else { continue }
            let s = Double(ac[lag]) * weight(Double(lag))
            if s > bestScore { bestScore = s; bestLag = lag }
        }
        guard bestLag > 0, bestScore > 0 else { return nil }
        // 이웃 세 점으로 봉우리 위치를 더 정확히
        let y0 = Double(ac[bestLag - 1]), y1 = Double(ac[bestLag]), y2 = Double(ac[bestLag + 1])
        let denom = y0 - 2 * y1 + y2
        let shift = denom != 0 ? min(max(0.5 * (y0 - y2) / denom, -0.5), 0.5) : 0
        return 60 * fps / (Double(bestLag) + shift)
    }

    /// 박 간격 period(칸)로 곡 전체 타격을 한 박 안의 위치별로 모은다.
    /// 템포가 맞으면 한 곳에 또렷이 모이고(점수 큼), 틀리면 퍼진다. phase 는 가장 많이 모인 위치(0…1).
    static func phaseHistogram(env: [Float], period: Double) -> (score: Float, phase: Double) {
        let bins = 64
        var hist = [Float](repeating: 0, count: bins)
        let inv = 1 / period
        for i in 0..<env.count {
            let v = env[i]
            if v == 0 { continue }
            let x = Double(i) * inv
            let b = Int((x - x.rounded(.down)) * Double(bins)) % bins
            hist[b] += v
        }
        // 이웃과 묶어 부드럽게
        var best = 0
        var bestVal: Float = -1
        var smooth = [Float](repeating: 0, count: bins)
        for b in 0..<bins {
            let v = hist[(b + bins - 1) % bins] + 2 * hist[b] + hist[(b + 1) % bins]
            smooth[b] = v
            if v > bestVal { bestVal = v; best = b }
        }
        let y0 = Double(smooth[(best + bins - 1) % bins]), y1 = Double(bestVal), y2 = Double(smooth[(best + 1) % bins])
        let denom = y0 - 2 * y1 + y2
        let shift = denom != 0 ? min(max(0.5 * (y0 - y2) / denom, -0.5), 0.5) : 0
        var phase = (Double(best) + 0.5 + shift) / Double(bins)
        phase -= phase.rounded(.down)
        return (bestVal, phase)
    }
}
