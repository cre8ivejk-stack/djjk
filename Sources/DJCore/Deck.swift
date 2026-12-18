import AVFoundation
import Observation

/// 덱 하나: 곡 올리기, 재생·일시정지·정지, 위치 이동, 파형.
@MainActor
@Observable
public final class Deck {
    public let name: String

    public private(set) var title: String?
    public private(set) var artist: String?
    public private(set) var fileURL: URL?
    public private(set) var duration: Double = 0
    public private(set) var currentTime: Double = 0
    public private(set) var isPlaying = false
    public private(set) var waveform: Waveform?
    public private(set) var isAnalyzing = false
    public private(set) var errorMessage: String?

    public var isLoaded: Bool { fileURL != nil }
    public var remainingTime: Double { max(0, duration - currentTime) }

    // MARK: 믹서 채널 (볼륨·EQ)

    /// 덱 볼륨 0…1
    public var volume: Float = 1 { didSet { applyGain() } }
    /// EQ 세기(dB). 가장 낮게(-26 dB) 내리면 그 대역을 끈다(킬).
    public var eqLow: Float = 0 { didSet { applyEQ() } }
    public var eqMid: Float = 0 { didSet { applyEQ() } }
    public var eqHigh: Float = 0 { didSet { applyEQ() } }
    public static let eqRange: ClosedRange<Float> = -26...6

    /// 크로스페이더가 이 덱에 주는 몫 0…1 (Mixer 가 정한다)
    public internal(set) var crossfaderGain: Float = 1 { didSet { applyGain() } }

    /// 실제로 나가는 소리 크기 = 볼륨 × 크로스페이더 몫
    public var outputGain: Float { channel.outputVolume }

    @ObservationIgnored private let player = AVAudioPlayerNode()
    @ObservationIgnored private let channel = AVAudioMixerNode()
    @ObservationIgnored private let eq = AVAudioUnitEQ(numberOfBands: 3)
    @ObservationIgnored private var file: AVAudioFile?
    @ObservationIgnored private var sampleRate: Double = 44_100
    /// 마지막으로 재생을 시작(또는 멈춤)한 위치(프레임)
    @ObservationIgnored private var startFrame: AVAudioFramePosition = 0
    /// 예전에 예약한 재생이 끝났다는 알림을 무시하기 위한 번호
    @ObservationIgnored private var scheduleToken = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var loadToken = 0

    public init(name: String) {
        self.name = name
        setUpEQ()
        AudioEngine.shared.attachChannel(player: player, channel: channel, eq: eq)
        applyGain()
    }

    /// 손잡이 세 개를 모두 가운데(0 dB)로
    public func resetEQ() {
        eqLow = 0; eqMid = 0; eqHigh = 0
    }

    private func setUpEQ() {
        let low = eq.bands[0], mid = eq.bands[1], high = eq.bands[2]
        low.filterType = .lowShelf
        low.frequency = 120
        mid.filterType = .parametric
        mid.frequency = 1_000
        mid.bandwidth = 2.0
        high.filterType = .highShelf
        high.frequency = 4_000
        for b in eq.bands { b.gain = 0; b.bypass = false }
        eq.globalGain = 0
    }

    private func applyEQ() {
        func db(_ v: Float) -> Float { v <= Deck.eqRange.lowerBound + 0.1 ? -96 : min(max(v, Deck.eqRange.lowerBound), Deck.eqRange.upperBound) }
        eq.bands[0].gain = db(eqLow)
        eq.bands[1].gain = db(eqMid)
        eq.bands[2].gain = db(eqHigh)
    }

    private func applyGain() {
        channel.outputVolume = min(max(volume, 0), 1) * min(max(crossfaderGain, 0), 1)
    }

    // MARK: 곡 올리기

    public func load(url: URL, title: String? = nil, artist: String? = nil) {
        stopPlayer()
        loadToken += 1
        let token = loadToken
        do {
            let f = try AVAudioFile(forReading: url)
            file = f
            sampleRate = f.processingFormat.sampleRate
            AudioEngine.shared.reconnect(player, to: channel, format: f.processingFormat)
            fileURL = url
            self.title = (title?.isEmpty == false) ? title : url.deletingPathExtension().lastPathComponent
            self.artist = artist
            duration = Double(f.length) / sampleRate
            startFrame = 0
            currentTime = 0
            errorMessage = nil
        } catch {
            file = nil
            fileURL = nil
            self.title = nil
            self.artist = nil
            duration = 0
            currentTime = 0
            waveform = nil
            errorMessage = "이 파일은 열 수 없어요: \(url.lastPathComponent)"
            return
        }

        waveform = nil
        isAnalyzing = true
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { try? Waveform.analyze(url: url) }.value
            guard let self, self.loadToken == token else { return }
            self.waveform = result
            self.isAnalyzing = false
        }
    }

    // MARK: 재생 조작

    public func togglePlay() {
        isPlaying ? pause() : play()
    }

    public func play() {
        guard let file, !isPlaying else { return }
        do {
            try AudioEngine.shared.startIfNeeded()
        } catch {
            errorMessage = "소리 장치를 켤 수 없어요"
            return
        }
        if startFrame >= file.length { startFrame = 0 }
        schedule(from: startFrame)
        player.play()
        isPlaying = true
        startTimer()
    }

    public func pause() {
        guard isPlaying else { return }
        let frame = currentFrame()
        stopPlayer()
        startFrame = frame
        currentTime = Double(frame) / sampleRate
    }

    /// 멈추고 곡 처음으로 돌아간다.
    public func stop() {
        stopPlayer()
        startFrame = 0
        currentTime = 0
    }

    /// 곡 안의 원하는 시각(초)으로 이동한다. 재생 중이면 그 자리부터 계속 재생.
    public func seek(to seconds: Double) {
        guard let file else { return }
        let clamped = min(max(0, seconds), duration)
        let frame = min(AVAudioFramePosition(clamped * sampleRate), file.length)
        startFrame = frame
        currentTime = Double(frame) / sampleRate
        if isPlaying {
            schedule(from: frame)
            player.play()
        }
    }

    // MARK: 내부

    private func schedule(from frame: AVAudioFramePosition) {
        guard let file else { return }
        scheduleToken += 1
        let token = scheduleToken
        player.stop()
        let remaining = file.length - frame
        guard remaining > 0 else { return }
        player.scheduleSegment(file, startingFrame: frame, frameCount: AVAudioFrameCount(remaining),
                               at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in self?.playbackFinished(token: token) }
        }
    }

    private func playbackFinished(token: Int) {
        guard token == scheduleToken, isPlaying else { return }
        stopPlayer()
        startFrame = file?.length ?? 0
        currentTime = duration
    }

    private func stopPlayer() {
        scheduleToken += 1
        player.stop()
        isPlaying = false
        timer?.invalidate()
        timer = nil
    }

    private func currentFrame() -> AVAudioFramePosition {
        guard isPlaying, let file,
              let nodeTime = player.lastRenderTime,
              let playerTime = player.playerTime(forNodeTime: nodeTime) else { return startFrame }
        return min(startFrame + max(0, playerTime.sampleTime), file.length)
    }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying else { return }
                self.currentTime = Double(self.currentFrame()) / self.sampleRate
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
