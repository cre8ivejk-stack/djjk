@preconcurrency import AVFoundation
import Observation

/// 효과음 샘플러: 패드 8개. 누르면 효과음이 바로 처음부터 나온다.
/// 소리는 덱·크로스페이더를 거치지 않고 전체 믹서에 바로 겹친다(믹스 위에 얹힘).
/// 기본 효과음은 앱이 직접 합성해서 만든다(녹음 파일을 쓰지 않아 저작권 문제가 없다).
/// 패드마다 내 소리 파일을 넣을 수 있고, 설정은 sampler.json 에 저장한다.
@MainActor
@Observable
public final class Sampler {
    public static let padCount = 8
    /// 내 파일은 앞 30초까지만 쓴다(효과음 용도)
    public nonisolated static let maxCustomSeconds: Double = 30

    public nonisolated static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("djjk", isDirectory: true).appendingPathComponent("sampler.json")
    }

    /// 패드 하나
    public struct Pad: Identifiable, Equatable, Sendable {
        public let id: Int
        public var name: String
        /// 내 파일을 넣었으면 그 경로. nil 이면 기본 효과음
        public var customPath: String?
        /// 패드 소리 크기 0…1
        public var volume: Float
        public internal(set) var isPlaying = false
        /// 소리 길이(초)
        public internal(set) var duration: Double = 0
        /// 내 파일을 못 읽어 기본음으로 대신 낼 때의 안내
        public internal(set) var problem: String?

        public var sound: SynthSound { SynthSound.allCases[id % SynthSound.allCases.count] }
        public var isCustom: Bool { customPath != nil }
    }

    public private(set) var pads: [Pad]
    /// 샘플러 전체 소리 크기 0…1
    public private(set) var masterVolume: Float = 0.8

    public func setMasterVolume(_ v: Float) {
        let v = min(max(v, 0), 1)
        guard v != masterVolume else { return }
        masterVolume = v
        samplerMixer.outputVolume = v
        save()
    }

    @ObservationIgnored public let fileURL: URL?
    /// 모든 패드 소리를 이 형식으로 맞춰 둔다(재생기 연결 형식이 하나라 갈아 끼우기 쉽다)
    nonisolated static let format = AVAudioFormat(standardFormatWithSampleRate: SynthSound.sampleRate, channels: 2)!

    @ObservationIgnored private var buffers: [AVAudioPCMBuffer?]
    @ObservationIgnored private let players: [AVAudioPlayerNode]
    @ObservationIgnored private let samplerMixer = AVAudioMixerNode()
    /// 같은 패드를 다시 누르면 앞 재생의 "끝남" 알림을 무시하려고 센다
    @ObservationIgnored private var generation: [Int]
    @ObservationIgnored private let connectAudio: Bool

    /// - connectAudio: false 면 소리 엔진에 붙이지 않는다(시험용)
    public init(fileURL: URL? = Sampler.defaultFileURL, connectAudio: Bool = true) {
        self.fileURL = fileURL
        self.connectAudio = connectAudio
        pads = (0..<Self.padCount).map { i in
            let s = SynthSound.allCases[i % SynthSound.allCases.count]
            return Pad(id: i, name: s.name, customPath: nil, volume: 0.9)
        }
        buffers = Array(repeating: nil, count: Self.padCount)
        players = (0..<Self.padCount).map { _ in AVAudioPlayerNode() }
        generation = Array(repeating: 0, count: Self.padCount)

        load()
        for i in pads.indices { prepareBuffer(i) }
        samplerMixer.outputVolume = masterVolume

        if connectAudio {
            let engine = AudioEngine.shared.engine
            engine.attach(samplerMixer)
            // 덱과 함께 모음 버스로(소리 깨짐 막기를 함께 거치게)
            engine.connect(samplerMixer, to: AudioEngine.shared.masterBus, format: Self.format)
            for (i, p) in players.enumerated() {
                engine.attach(p)
                engine.connect(p, to: samplerMixer, format: Self.format)
                p.volume = pads[i].volume
            }
            _ = try? AudioEngine.shared.startIfNeeded()
        }
    }

    // MARK: 누르기·멈추기

    /// 패드를 누른다: 처음부터 다시 낸다(이미 나는 중이어도 처음부터)
    public func trigger(_ i: Int) {
        guard pads.indices.contains(i), let buffer = buffers[i] else { return }
        generation[i] += 1
        pads[i].isPlaying = true
        guard connectAudio else { return }
        let p = players[i]
        _ = try? AudioEngine.shared.startIfNeeded()
        p.stop()
        let g = generation[i]
        p.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self] _ in
            // 이 알림 안에서는 재생기를 건드리지 않는다(교착 방지). 화면 표시만 바꾼다
            Task { @MainActor in self?.finished(i, generation: g) }
        }
        p.play()
    }

    public func stop(_ i: Int) {
        guard pads.indices.contains(i) else { return }
        generation[i] += 1
        pads[i].isPlaying = false
        if connectAudio { players[i].stop() }
    }

    public func stopAll() {
        for i in pads.indices { stop(i) }
    }

    private func finished(_ i: Int, generation g: Int) {
        guard generation[i] == g else { return }
        pads[i].isPlaying = false
    }

    // MARK: 설정

    public func setVolume(_ i: Int, _ v: Float) {
        guard pads.indices.contains(i) else { return }
        let v = min(max(v, 0), 1)
        pads[i].volume = v
        if connectAudio { players[i].volume = v }
        save()
    }

    public func rename(_ i: Int, _ name: String) {
        guard pads.indices.contains(i) else { return }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let final = n.isEmpty ? (pads[i].isCustom ? "내 소리" : pads[i].sound.name) : String(n.prefix(20))
        guard pads[i].name != final else { return }
        pads[i].name = final
        save()
    }

    /// 내 소리 파일을 패드에 넣는다. 못 읽으면 오류를 던지고 패드는 그대로 둔다.
    public func assignFile(_ i: Int, url: URL) throws {
        guard pads.indices.contains(i) else { return }
        let buffer = try Self.readSoundFile(url)
        stop(i)
        buffers[i] = buffer
        pads[i].customPath = url.standardizedFileURL.path
        pads[i].name = String(url.deletingPathExtension().lastPathComponent.prefix(20))
        pads[i].duration = Double(buffer.frameLength) / Self.format.sampleRate
        pads[i].problem = nil
        save()
    }

    /// 기본 효과음으로 되돌린다
    public func resetToDefault(_ i: Int) {
        guard pads.indices.contains(i) else { return }
        stop(i)
        pads[i].customPath = nil
        pads[i].name = pads[i].sound.name
        pads[i].problem = nil
        prepareBuffer(i)
        save()
    }

    private func prepareBuffer(_ i: Int) {
        if let path = pads[i].customPath {
            do {
                let b = try Self.readSoundFile(URL(fileURLWithPath: path))
                buffers[i] = b
                pads[i].duration = Double(b.frameLength) / Self.format.sampleRate
                pads[i].problem = nil
                return
            } catch {
                pads[i].problem = "넣어 둔 파일을 못 읽어 기본 효과음을 내요"
            }
        }
        let b = pads[i].sound.makeBuffer()
        buffers[i] = b
        pads[i].duration = Double(b.frameLength) / Self.format.sampleRate
    }

    // MARK: 파일 읽기

    public enum SoundFileError: LocalizedError {
        case empty
        case cannotConvert
        public var errorDescription: String? {
            switch self {
            case .empty: return "소리가 들어 있지 않은 파일이에요"
            case .cannotConvert: return "이 파일 형식은 읽을 수 없어요"
            }
        }
    }

    /// 소리 파일을 읽어 샘플러 형식(44.1kHz 스테레오)으로 바꾼다. 앞 30초까지만.
    nonisolated static func readSoundFile(_ url: URL) throws -> AVAudioPCMBuffer {
        let file = try AVAudioFile(forReading: url)
        let inFormat = file.processingFormat
        let maxFrames = AVAudioFrameCount(min(Double(file.length), maxCustomSeconds * inFormat.sampleRate))
        guard maxFrames > 0, let input = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: maxFrames) else {
            throw SoundFileError.empty
        }
        // 파일 읽기는 한 번에 다 안 줄 때가 있어 조각으로 끝까지 읽는다
        guard let piece = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: 16_384),
              let whole = input.floatChannelData else { throw SoundFileError.cannotConvert }
        while input.frameLength < maxFrames {
            try file.read(into: piece, frameCount: min(16_384, maxFrames - input.frameLength))
            guard piece.frameLength > 0, let part = piece.floatChannelData else { break }
            for ch in 0..<Int(inFormat.channelCount) {
                (whole[ch] + Int(input.frameLength)).update(from: part[ch], count: Int(piece.frameLength))
            }
            input.frameLength += piece.frameLength
        }
        guard input.frameLength > 0 else { throw SoundFileError.empty }
        if inFormat == format { return input }

        guard let converter = AVAudioConverter(from: inFormat, to: format) else { throw SoundFileError.cannotConvert }
        if inFormat.channelCount == 1 { converter.channelMap = [0, 0] }   // 한 채널 소리는 양쪽에 똑같이
        let ratio = format.sampleRate / inFormat.sampleRate
        // 바꾸기 장치가 끝 조각을 덜 내줄 수 있어, 뒤에 무음을 덧대고 원래 길이만큼만 쓴다
        let pad: AVAudioFrameCount = 8192
        guard let padded = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: input.frameLength + pad),
              let src = input.floatChannelData, let dst = padded.floatChannelData else {
            throw SoundFileError.cannotConvert
        }
        for ch in 0..<Int(inFormat.channelCount) {
            dst[ch].update(from: src[ch], count: Int(input.frameLength))
            (dst[ch] + Int(input.frameLength)).update(repeating: 0, count: Int(pad))
        }
        padded.frameLength = input.frameLength + pad
        let capacity = AVAudioFrameCount((Double(input.frameLength) * ratio).rounded())
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            throw SoundFileError.cannotConvert
        }
        // 바꾸기 장치는 끝부분을 한 번에 다 내주지 않으므로, 다 나올 때까지 조각으로 받아 이어 붙인다
        guard let chunk = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
            throw SoundFileError.cannotConvert
        }
        var fed = false
        while true {
            var convError: NSError?
            chunk.frameLength = 0
            let status = converter.convert(to: chunk, error: &convError) { _, outStatus in
                if fed { outStatus.pointee = .endOfStream; return nil }
                fed = true
                outStatus.pointee = .haveData
                return padded
            }
            if status == .error { throw convError ?? SoundFileError.cannotConvert }
            let n = Int(min(chunk.frameLength, output.frameCapacity - output.frameLength))
            if n > 0 {
                for ch in 0..<Int(format.channelCount) {
                    (output.floatChannelData![ch] + Int(output.frameLength))
                        .update(from: chunk.floatChannelData![ch], count: n)
                }
                output.frameLength += AVAudioFrameCount(n)
            }
            if status == .endOfStream || chunk.frameLength == 0 || output.frameLength >= capacity { break }
        }
        guard output.frameLength > 0 else { throw SoundFileError.cannotConvert }
        return output
    }

    // MARK: 저장

    private struct FileBody: Codable {
        struct PadBody: Codable {
            var name: String
            var customPath: String?
            var volume: Float
        }
        var version: Int
        var masterVolume: Float
        var pads: [PadBody]
    }

    private func load() {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return }
        guard let body = try? JSONDecoder().decode(FileBody.self, from: data) else {
            // 읽을 수 없는 파일은 덮어쓰지 않게 옆에 옮겨 둔다
            let f = DateFormatter()
            f.dateFormat = "yyyyMMdd-HHmmss"
            let backup = fileURL.deletingLastPathComponent()
                .appendingPathComponent("sampler-읽지못함-\(f.string(from: Date())).json")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
            return
        }
        masterVolume = min(max(body.masterVolume, 0), 1)
        for (i, p) in body.pads.prefix(Self.padCount).enumerated() {
            pads[i].name = p.name
            pads[i].customPath = p.customPath
            pads[i].volume = min(max(p.volume, 0), 1)
        }
    }

    private func save() {
        guard let fileURL else { return }
        let body = FileBody(version: 1, masterVolume: masterVolume,
                            pads: pads.map { .init(name: $0.name, customPath: $0.customPath, volume: $0.volume) })
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(body) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}

// MARK: - 기본 효과음(합성)

/// 앱이 직접 만드는 기본 효과음 8가지. 녹음이 아니라 수식으로 만든 소리라 저작권 걱정이 없다.
public enum SynthSound: Int, CaseIterable, Sendable {
    case airHorn, siren, laser, riser, boom, downSweep, whistle, alarm

    public static let sampleRate: Double = 44_100

    public var name: String {
        switch self {
        case .airHorn: return "에어혼"
        case .siren: return "사이렌"
        case .laser: return "레이저"
        case .riser: return "올라가기"
        case .boom: return "쿵(임팩트)"
        case .downSweep: return "내려가기"
        case .whistle: return "호루라기"
        case .alarm: return "경보음"
        }
    }

    /// 한 채널 소리(−1…1)
    public func samples() -> [Float] {
        let sr = Self.sampleRate
        var out: [Float]
        switch self {
        case .airHorn: out = Self.airHorn(sr)
        case .siren: out = Self.siren(sr)
        case .laser: out = Self.laser(sr)
        case .riser: out = Self.riser(sr)
        case .boom: out = Self.boom(sr)
        case .downSweep: out = Self.downSweep(sr)
        case .whistle: out = Self.whistle(sr)
        case .alarm: out = Self.alarm(sr)
        }
        Self.normalize(&out, peak: 0.8)
        Self.fadeEdges(&out, sr: sr)
        return out
    }

    /// 샘플러 형식(44.1kHz 스테레오) 버퍼
    public func makeBuffer() -> AVAudioPCMBuffer {
        let s = samples()
        let b = AVAudioPCMBuffer(pcmFormat: Sampler.format, frameCapacity: AVAudioFrameCount(s.count))!
        b.frameLength = AVAudioFrameCount(s.count)
        for ch in 0..<Int(Sampler.format.channelCount) {
            let dst = b.floatChannelData![ch]
            s.withUnsafeBufferPointer { src in dst.update(from: src.baseAddress!, count: s.count) }
        }
        return b
    }

    // MARK: 만드는 법

    private static let twoPi = 2 * Double.pi

    /// 에어혼: 톱니파 세 개(살짝 어긋난 음 + 5도 위)를 세게 찌그러뜨려 "빠-빠-빠아앙" 세 번
    private static func airHorn(_ sr: Double) -> [Float] {
        let blasts: [(start: Double, length: Double)] = [(0, 0.17), (0.24, 0.17), (0.48, 0.95)]
        var out = [Float](repeating: 0, count: Int(1.5 * sr))
        let base = 370.0
        let voices = [base, base * 1.006, base * 1.498, base * 0.5]
        for blast in blasts {
            var phases = [Double](repeating: 0, count: voices.count)
            let n = Int(blast.length * sr), s0 = Int(blast.start * sr)
            for k in 0..<n where s0 + k < out.count {
                let t = Double(k) / sr
                let bend = 0.88 + 0.12 * min(1, t / 0.04)          // 처음에 살짝 아래에서 올라붙음
                var v = 0.0
                for (j, f) in voices.enumerated() {
                    phases[j] += f * bend / sr
                    phases[j] -= floor(phases[j])
                    v += (2 * phases[j] - 1) * (j == 3 ? 0.6 : 1)    // 톱니파
                }
                let env = min(1, t / 0.012) * min(1, (blast.length - t) / 0.05)
                out[s0 + k] = Float(tanh(v * 0.9) * env)
            }
        }
        return out
    }

    /// 사이렌: 둥근 네모파 음이 650~1300Hz 사이를 오르내림(약 3초)
    private static func siren(_ sr: Double) -> [Float] {
        let n = Int(3.0 * sr)
        var out = [Float](repeating: 0, count: n)
        var phase = 0.0
        for k in 0..<n {
            let t = Double(k) / sr
            let lfo = 0.5 - 0.5 * cos(twoPi * 0.75 * t)               // 0→1→0, 1.33초에 한 번
            let f = 650 * pow(2, lfo)                               // 650 ~ 1300Hz
            phase += twoPi * f / sr
            out[k] = Float(tanh(3 * sin(phase)) * 0.8 + 0.2 * sin(2 * phase))
        }
        return out
    }

    /// 레이저: 높은 곳에서 뚝 떨어지는 "퓨웅" 네 번
    private static func laser(_ sr: Double) -> [Float] {
        let shot = 0.2, gap = 0.26, count = 4
        var out = [Float](repeating: 0, count: Int((gap * Double(count - 1) + shot + 0.05) * sr))
        for c in 0..<count {
            var phase = 0.0
            let s0 = Int(Double(c) * gap * sr), n = Int(shot * sr)
            for k in 0..<n where s0 + k < out.count {
                let t = Double(k) / sr
                let f = 2600 * pow(180.0 / 2600, t / shot)
                phase += twoPi * f / sr
                let env = exp(-t / 0.09) * min(1, t / 0.003)
                out[s0 + k] = Float(tanh(4 * sin(phase)) * env)
            }
        }
        return out
    }

    /// 올라가기(라이저): 쉬는 소리(노이즈)가 점점 밝아지고 커지며 음도 올라감(4초)
    private static func riser(_ sr: Double) -> [Float] {
        let length = 4.0, n = Int(length * sr)
        var out = [Float](repeating: 0, count: n)
        var noise = Noise(), lp = 0.0, phase = 0.0
        for k in 0..<n {
            let t = Double(k) / sr, x = t / length
            let fc = 200 * pow(60, x)                                // 200Hz → 12kHz
            lp += (1 - exp(-twoPi * fc / sr)) * (noise.next() - lp)
            let f = 220 * pow(8, x)                                  // 220Hz → 1760Hz
            phase += twoPi * f / sr
            let tone = sin(phase) + 0.5 * sin(phase * 1.5)
            out[k] = Float((lp * 1.6 + tone * 0.25) * pow(x, 1.6))
        }
        return out
    }

    /// 쿵(임팩트): 낮게 떨어지는 큰 북 + 짧은 "착" 소리, 길게 울림
    private static func boom(_ sr: Double) -> [Float] {
        let n = Int(2.6 * sr)
        var out = [Float](repeating: 0, count: n)
        var noise = Noise(), lp = 0.0, phase = 0.0
        for k in 0..<n {
            let t = Double(k) / sr
            let f = 38 + 90 * exp(-t / 0.12)                         // 128Hz → 38Hz
            phase += twoPi * f / sr
            let body = sin(phase) * exp(-t / 0.75)
            lp += 0.25 * (noise.next() - lp)
            let click = lp * exp(-t / 0.025) * 2.5
            out[k] = Float(tanh(1.8 * (body + click)))
        }
        return out
    }

    /// 내려가기: 밝은 쉬는 소리가 점점 어두워지며 사라짐(2.5초)
    private static func downSweep(_ sr: Double) -> [Float] {
        let length = 2.5, n = Int(length * sr)
        var out = [Float](repeating: 0, count: n)
        var noise = Noise(), lp = 0.0
        for k in 0..<n {
            let t = Double(k) / sr, x = t / length
            let fc = 12_000 * pow(150.0 / 12_000, x)
            lp += (1 - exp(-twoPi * fc / sr)) * (noise.next() - lp)
            out[k] = Float(lp * (1 - x) * min(1, t / 0.02))
        }
        return out
    }

    /// 호루라기: 높은 휘파람이 빠르게 떨리며 "삑 삑 삐이익"
    private static func whistle(_ sr: Double) -> [Float] {
        let parts: [(Double, Double)] = [(0, 0.22), (0.32, 0.22), (0.64, 0.7)]
        var out = [Float](repeating: 0, count: Int(1.4 * sr))
        var noise = Noise()
        for (start, length) in parts {
            var phase = 0.0
            let s0 = Int(start * sr), n = Int(length * sr)
            for k in 0..<n where s0 + k < out.count {
                let t = Double(k) / sr
                let trill = sin(twoPi * 30 * t)                       // 알이 굴러 떨리는 소리
                phase += twoPi * (2900 + 90 * trill) / sr
                let env = min(1, t / 0.01) * min(1, (length - t) / 0.03)
                let v = sin(phase) * (0.65 + 0.35 * trill) + noise.next() * 0.06
                out[s0 + k] = Float(v * env)
            }
        }
        return out
    }

    /// 경보음: 높은 "삐삐삐삐" 여섯 번
    private static func alarm(_ sr: Double) -> [Float] {
        let beep = 0.11, gap = 0.17, count = 6
        var out = [Float](repeating: 0, count: Int((gap * Double(count) + 0.05) * sr))
        for c in 0..<count {
            var phase = 0.0
            let s0 = Int(Double(c) * gap * sr), n = Int(beep * sr)
            for k in 0..<n where s0 + k < out.count {
                let t = Double(k) / sr
                phase += twoPi * 1850 / sr
                let env = min(1, t / 0.004) * min(1, (beep - t) / 0.006)
                out[s0 + k] = Float(tanh(2.5 * sin(phase)) * env)
            }
        }
        return out
    }

    private static func normalize(_ s: inout [Float], peak: Float) {
        let m = s.reduce(0) { max($0, abs($1)) }
        guard m > 0 else { return }
        let g = peak / m
        for i in s.indices { s[i] *= g }
    }

    /// 처음·끝 5ms 를 부드럽게(딸깍 소리 방지)
    private static func fadeEdges(_ s: inout [Float], sr: Double) {
        let n = min(Int(0.005 * sr), s.count / 2)
        guard n > 0 else { return }
        for i in 0..<n {
            let g = Float(i) / Float(n)
            s[i] *= g
            s[s.count - 1 - i] *= g
        }
    }

    /// 늘 같은 소리가 나도록 정해진 순서의 쉬는 소리(−1…1)
    private struct Noise {
        var state: UInt32 = 0x1234_5678
        mutating func next() -> Double {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Double(state) / Double(UInt32.max) * 2 - 1
        }
    }
}
