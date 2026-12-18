import AVFoundation

/// 곡 전체의 소리 크기(봉우리) 목록. 1초에 `peaksPerSecond` 개씩, 0~1 사이 값.
/// 저음(약 200Hz 아래)·중음·고음(약 2.5kHz 위) 세 갈래 크기도 함께 담아 파형을 3색으로 그린다.
public struct Waveform: Sendable, Equatable {
    public let peaks: [Float]
    public let peaksPerSecond: Double
    /// 갈래별 봉우리(0~1, 전체 봉우리와 같은 비율로 맞춤). 비어 있으면 갈래 정보 없음
    public let lows: [Float]
    public let mids: [Float]
    public let highs: [Float]

    /// 한 구간의 갈래별 크기
    public struct Bands: Sendable, Equatable {
        public var low: Float
        public var mid: Float
        public var high: Float
    }

    public init(peaks: [Float], peaksPerSecond: Double,
                lows: [Float] = [], mids: [Float] = [], highs: [Float] = []) {
        self.peaks = peaks
        self.peaksPerSecond = peaksPerSecond
        self.lows = lows
        self.mids = mids
        self.highs = highs
    }

    public var duration: Double { Double(peaks.count) / peaksPerSecond }
    public var hasBands: Bool { !lows.isEmpty && lows.count == peaks.count }

    private func range(from: Double, to: Double) -> Range<Int>? {
        let start = Int((from * peaksPerSecond).rounded(.down))
        let end = max(start + 1, Int((to * peaksPerSecond).rounded(.up)))
        let lo = max(0, start), hi = min(peaks.count, end)
        return lo < hi ? lo..<hi : nil
    }

    /// 시간 구간 [from, to) 안의 가장 큰 봉우리. 구간이 곡 밖이면 nil.
    public func peak(from: Double, to: Double) -> Float? {
        guard let r = range(from: from, to: to) else { return nil }
        var m: Float = 0
        for i in r where peaks[i] > m { m = peaks[i] }
        return m
    }

    /// 시간 구간 [from, to) 안의 갈래별 가장 큰 값. 곡 밖이거나 갈래 정보가 없으면 nil.
    public func bands(from: Double, to: Double) -> Bands? {
        guard hasBands, let r = range(from: from, to: to) else { return nil }
        var b = Bands(low: 0, mid: 0, high: 0)
        for i in r {
            if lows[i] > b.low { b.low = lows[i] }
            if mids[i] > b.mid { b.mid = mids[i] }
            if highs[i] > b.high { b.high = highs[i] }
        }
        return b
    }

    /// 음악 파일을 처음부터 끝까지 읽어 파형을 만든다. 오래 걸리므로 백그라운드에서 부른다.
    public static func analyze(url: URL, peaksPerSecond: Double = 100) throws -> Waveform {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let channels = Int(format.channelCount)
        let sampleRate = format.sampleRate
        let framesPerPeak = max(1, Int(sampleRate / peaksPerSecond))
        let chunk: AVAudioFrameCount = 1 << 16
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
            throw NSError(domain: "djjk", code: 1, userInfo: [NSLocalizedDescriptionKey: "소리 버퍼를 만들 수 없어요"])
        }

        let capacity = Int(Double(file.length) / Double(framesPerPeak)) + 1
        var peaks: [Float] = [], lows: [Float] = [], mids: [Float] = [], highs: [Float] = []
        peaks.reserveCapacity(capacity); lows.reserveCapacity(capacity)
        mids.reserveCapacity(capacity); highs.reserveCapacity(capacity)

        // 갈래 나누기: 갈래마다 따로 거른다(한 단 필터를 두 번 겹쳐 12dB/옥타브).
        // 저음 = 200Hz 아래만 통과, 고음 = 2.5kHz 위만 통과, 중음 = 200Hz 위만 통과 → 2.5kHz 아래만 통과
        // (빼기로 나누면 필터의 위상 차이 때문에 저음이 중음으로 새어 나와서 이렇게 한다)
        func coef(_ hz: Double) -> Float { Float(1 - exp(-2 * Double.pi * hz / sampleRate)) }
        let aLow = coef(200), aHigh = coef(2500)
        var l1: Float = 0, l2: Float = 0              // 저음
        var p1: Float = 0, p2: Float = 0              // 고음(저역 통과를 빼서 고역 통과)
        var q1: Float = 0, q2: Float = 0, r1: Float = 0, r2: Float = 0   // 중음

        var current: Float = 0, cLow: Float = 0, cMid: Float = 0, cHigh: Float = 0
        var count = 0
        let invChannels = 1 / Float(max(1, channels))

        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: chunk)
            let n = Int(buffer.frameLength)
            if n == 0 { break }
            guard let data = buffer.floatChannelData else { break }
            for f in 0..<n {
                var v: Float = 0
                var sum: Float = 0
                for c in 0..<channels {
                    let x = data[c][f]
                    sum += x
                    let s = abs(x)
                    if s > v { v = s }
                }
                let x = sum * invChannels
                l1 += aLow * (x - l1); l2 += aLow * (l1 - l2)
                p1 += aHigh * (x - p1); let hA = x - p1
                p2 += aHigh * (hA - p2); let hB = hA - p2
                q1 += aLow * (x - q1); let mA = x - q1
                q2 += aLow * (mA - q2); let mB = mA - q2
                r1 += aHigh * (mB - r1); r2 += aHigh * (r1 - r2)
                let low = abs(l2), mid = abs(r2), high = abs(hB)
                if v > current { current = v }
                if low > cLow { cLow = low }
                if mid > cMid { cMid = mid }
                if high > cHigh { cHigh = high }
                count += 1
                if count == framesPerPeak {
                    peaks.append(current); lows.append(cLow); mids.append(cMid); highs.append(cHigh)
                    current = 0; cLow = 0; cMid = 0; cHigh = 0
                    count = 0
                }
            }
        }
        if count > 0 { peaks.append(current); lows.append(cLow); mids.append(cMid); highs.append(cHigh) }

        // 가장 큰 값을 1로 맞춘다 (조용한 곡도 잘 보이게). 갈래도 같은 비율로 맞춰 서로 크기를 비교할 수 있게
        if let maxPeak = peaks.max(), maxPeak > 0 {
            let scale = 1 / maxPeak
            for i in peaks.indices {
                peaks[i] = min(1, peaks[i] * scale)
                lows[i] = min(1, lows[i] * scale)
                mids[i] = min(1, mids[i] * scale)
                highs[i] = min(1, highs[i] * scale)
            }
        }
        return Waveform(peaks: peaks, peaksPerSecond: sampleRate / Double(framesPerPeak),
                        lows: lows, mids: mids, highs: highs)
    }
}
