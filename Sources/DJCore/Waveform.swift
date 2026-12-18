import AVFoundation

/// 곡 전체의 소리 크기(봉우리) 목록. 1초에 `peaksPerSecond` 개씩, 0~1 사이 값.
public struct Waveform: Sendable, Equatable {
    public let peaks: [Float]
    public let peaksPerSecond: Double

    public init(peaks: [Float], peaksPerSecond: Double) {
        self.peaks = peaks
        self.peaksPerSecond = peaksPerSecond
    }

    public var duration: Double { Double(peaks.count) / peaksPerSecond }

    /// 시간 구간 [from, to) 안의 가장 큰 봉우리. 구간이 곡 밖이면 nil.
    public func peak(from: Double, to: Double) -> Float? {
        let start = Int((from * peaksPerSecond).rounded(.down))
        let end = max(start + 1, Int((to * peaksPerSecond).rounded(.up)))
        let lo = max(0, start), hi = min(peaks.count, end)
        guard lo < hi else { return nil }
        var m: Float = 0
        for i in lo..<hi where peaks[i] > m { m = peaks[i] }
        return m
    }

    /// 음악 파일을 처음부터 끝까지 읽어 파형을 만든다. 오래 걸리므로 백그라운드에서 부른다.
    public static func analyze(url: URL, peaksPerSecond: Double = 100) throws -> Waveform {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let channels = Int(format.channelCount)
        let framesPerPeak = max(1, Int(format.sampleRate / peaksPerSecond))
        let chunk: AVAudioFrameCount = 1 << 16
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
            throw NSError(domain: "djjk", code: 1, userInfo: [NSLocalizedDescriptionKey: "소리 버퍼를 만들 수 없어요"])
        }

        var peaks: [Float] = []
        peaks.reserveCapacity(Int(Double(file.length) / Double(framesPerPeak)) + 1)
        var current: Float = 0
        var count = 0

        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: chunk)
            let n = Int(buffer.frameLength)
            if n == 0 { break }
            guard let data = buffer.floatChannelData else { break }
            for f in 0..<n {
                var v: Float = 0
                for c in 0..<channels {
                    let s = abs(data[c][f])
                    if s > v { v = s }
                }
                if v > current { current = v }
                count += 1
                if count == framesPerPeak {
                    peaks.append(current)
                    current = 0
                    count = 0
                }
            }
        }
        if count > 0 { peaks.append(current) }

        // 가장 큰 값을 1로 맞춘다 (조용한 곡도 잘 보이게)
        if let maxPeak = peaks.max(), maxPeak > 0 {
            let scale = 1 / maxPeak
            for i in peaks.indices { peaks[i] = min(1, peaks[i] * scale) }
        }
        return Waveform(peaks: peaks, peaksPerSecond: Double(format.sampleRate) / Double(framesPerPeak))
    }
}
