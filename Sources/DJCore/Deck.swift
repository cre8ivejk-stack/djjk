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

    // MARK: 템포·박자

    /// 분석한 박자 격자(원래 속도 기준). 분석 전이거나 못 찾으면 nil
    public private(set) var beatGrid: BeatGrid?
    public private(set) var isAnalyzingBPM = false
    /// 템포 밀대 값(%). +2 면 2% 빠르게. Mixer.setTempo 로 바꾼다(싱크를 함께 다루려고)
    public internal(set) var tempoPercent: Double = 0 {
        didSet { if tempoPercent != oldValue { applyRate(); onTempoInputsChanged?() } }
    }
    /// 템포 밀대 범위(±%)
    public var tempoRange: Double = 8 {
        didSet { if abs(tempoPercent) > tempoRange { tempoPercent = min(max(tempoPercent, -tempoRange), tempoRange) } }
    }
    public static let tempoRanges: [Double] = [8, 16, 50]
    /// 키락: 켜면 템포를 바꿔도 음 높이는 그대로
    public var keyLock = false { didSet { applyRate() } }
    /// 싱크 켜짐: 다른 덱 템포를 따라간다(Mixer 가 다룬다)
    public internal(set) var isSyncOn = false

    /// 재생 속도 배율(1 = 원래 속도)
    public var playbackRate: Double { 1 + tempoPercent / 100 }
    /// 원래 BPM
    public var bpm: Double? { beatGrid?.bpm }
    /// 지금 템포가 반영된 BPM
    public var currentBPM: Double? { beatGrid.map { $0.bpm * playbackRate } }

    /// 박자 격자를 찾거나 바꿨을 때 (곡 목록에 알려 주기용)
    @ObservationIgnored public var onBeatGridChanged: ((URL, BeatGrid) -> Void)?
    /// 템포나 박자 격자가 바뀌었을 때 (Mixer 가 싱크 따라가기에 씀)
    @ObservationIgnored var onTempoInputsChanged: (() -> Void)?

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
    /// 키락 끔: 속도와 음 높이가 함께 바뀜(레코드판처럼)
    @ObservationIgnored private let varispeed = AVAudioUnitVarispeed()
    /// 키락 켬: 음 높이는 두고 속도만 바꿈
    @ObservationIgnored let timePitch = AVAudioUnitTimePitch()   // 시험에서 나가는 소리를 엿듣는 데 씀
    @ObservationIgnored private let channel = AVAudioMixerNode()
    @ObservationIgnored private let eq = AVAudioUnitEQ(numberOfBands: 3)
    @ObservationIgnored private var file: AVAudioFile?
    @ObservationIgnored private var sampleRate: Double = 44_100
    /// 마지막으로 재생을 시작(또는 멈춤)한 위치(프레임)
    @ObservationIgnored private var startFrame: AVAudioFramePosition = 0
    /// 재생 위치 계산 기준: 컴퓨터 시계 anchorHost 시각(= 엔진 시계 anchorClock)에 곡의 anchorFrame 위치였고,
    /// 그 뒤로 anchorRate 배속. 엔진 시계(실제로 처리한 시간)로 세서 엔진이 잠깐 멈춰도 소리와 어긋나지 않는다.
    /// (키락 장치는 소리를 미리 당겨 가서 재생기 숫자로는 위치를 알 수 없어 이렇게 직접 센다)
    @ObservationIgnored private var anchorFrame: Double = 0
    @ObservationIgnored private var anchorHost: UInt64 = 0
    @ObservationIgnored private var anchorClock: Double = 0
    /// 엔진 시계가 아직 안 돌 때 잡은 기준이면 false(그동안은 벽시계로 센다)
    @ObservationIgnored private var anchorOnEngineClock = false
    @ObservationIgnored private var anchorRate: Double = 1
    /// 소리 엔진을 막 다시 켜서 시작 시각을 모를 때: 재생기가 처음 움직이면 그걸로 기준을 다시 잡는다
    @ObservationIgnored private var anchorFromRenderer = false
    /// 재생 시작을 이만큼 뒤 정확한 시각으로 잡는다(초). 소리 장치가 한 차례 처리하는 시간보다 길어야 한다.
    static let startLead = 0.06
    /// 예전에 예약한 재생이 끝났다는 알림을 무시하기 위한 번호
    @ObservationIgnored private var scheduleToken = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var loadToken = 0

    public init(name: String) {
        self.name = name
        setUpEQ()
        AudioEngine.shared.attachChannel(player: player, varispeed: varispeed, timePitch: timePitch,
                                         channel: channel, eq: eq)
        applyGain()
        applyRate()
        // 소리 엔진을 미리 켜 둔다. 막 켠 엔진은 정해 준 시각에 정확히 시작하지 않아서(싱크가 틀어짐)
        _ = try? AudioEngine.shared.startIfNeeded()
    }

    private func applyRate() {
        // 재생 중이면 지금까지 온 위치를 옛 배속으로 셈해 두고 새 배속으로 이어 센다
        // (시작 시각을 기다리는 중이면 기준은 그대로 두고 배속만 바꾼다)
        let now = mach_absolute_time()
        if isPlaying, now > anchorHost {
            setAnchor(frame: frame(atHost: now), host: now)
        }
        anchorRate = playbackRate
        let r = Float(playbackRate)
        if keyLock {
            varispeed.rate = 1
            timePitch.rate = r
            timePitch.pitch = 0
            timePitch.bypass = false
        } else {
            varispeed.rate = r
            timePitch.rate = 1
            timePitch.bypass = true
        }
    }

    /// 분석이 반·두 배로 잡은 템포를 바로잡는다.
    public func doubleBPM() { if let g = beatGrid { setBeatGrid(g.doubled()) } }
    public func halveBPM() { if let g = beatGrid { setBeatGrid(g.halved()) } }

    private func setBeatGrid(_ grid: BeatGrid?) {
        beatGrid = grid
        if let grid, let url = fileURL { onBeatGridChanged?(url, grid) }
        onTempoInputsChanged?()
    }

    /// 지금 재생 위치(초). 화면용 currentTime(초당 30번 갱신)보다 정확해서 싱크에 쓴다.
    public var preciseTime: Double { Double(currentFrame()) / sampleRate }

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

    /// 곡을 올린다. knownBeatGrid 가 있으면(곡 목록에서 이미 분석함) 다시 분석하지 않는다.
    public func load(url: URL, title: String? = nil, artist: String? = nil, knownBeatGrid: BeatGrid? = nil) {
        stopPlayer()
        loadToken += 1
        let token = loadToken
        do {
            let f = try AVAudioFile(forReading: url)
            file = f
            sampleRate = f.processingFormat.sampleRate
            AudioEngine.shared.reconnect(player: player, varispeed: varispeed, timePitch: timePitch,
                                         channel: channel, format: f.processingFormat)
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
            beatGrid = nil
            isAnalyzingBPM = false
            errorMessage = "이 파일은 열 수 없어요: \(url.lastPathComponent)"
            onTempoInputsChanged?()
            return
        }

        if let knownBeatGrid {
            beatGrid = knownBeatGrid
            isAnalyzingBPM = false
            onTempoInputsChanged?()
        } else {
            beatGrid = nil
            isAnalyzingBPM = true
            onTempoInputsChanged?()
            Task { [weak self] in
                let grid = await Task.detached(priority: .userInitiated) { try? BPMAnalyzer.analyze(url: url) }.value
                guard let self, self.loadToken == token else { return }
                self.isAnalyzingBPM = false
                self.setBeatGrid(grid)
            }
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
        if startFrame >= file.length { startFrame = 0 }
        start(fromFrame: startFrame, atHostTime: nil)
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
        if isPlaying {
            start(fromFrame: frame, atHostTime: nil)
        } else {
            startFrame = frame
            currentTime = Double(frame) / sampleRate
        }
    }

    // MARK: 정확한 시각 다루기 (싱크용)

    /// 컴퓨터 시계로 hostTime 시각에 이 덱이 곡의 어디(초)를 재생하고 있을지. 재생 중이 아니면 멈춘 위치.
    func position(atHostTime host: UInt64) -> Double {
        guard isPlaying else { return Double(startFrame) / sampleRate }
        return frame(atHost: host) / sampleRate
    }

    /// 곡의 seconds 위치부터, 컴퓨터 시계로 hostTime 시각에 정확히 재생을 (다시) 시작한다.
    func play(from seconds: Double, atHostTime host: UInt64) {
        guard let file else { return }
        let clamped = min(max(0, seconds), duration)
        start(fromFrame: min(AVAudioFramePosition(clamped * sampleRate), file.length), atHostTime: host)
    }

    /// 재생기가 실제로 내보낸 양으로 센 위치(초). 키락을 끈 상태에서만 믿을 수 있어 시험에서 맞춰 보는 데만 쓴다.
    func rendererPosition() -> Double? {
        guard isPlaying, let nodeTime = player.lastRenderTime,
              let playerTime = player.playerTime(forNodeTime: nodeTime) else { return nil }
        return Double(startFrame + max(0, playerTime.sampleTime)) / sampleRate
    }

    /// frame 위치부터 host 시각(없으면 조금 뒤)에 재생을 시작하고 위치 계산 기준을 잡는다.
    private func start(fromFrame frame: AVAudioFramePosition, atHostTime host: UInt64?) {
        let justStarted: Bool
        do {
            justStarted = try AudioEngine.shared.startIfNeeded()
        } catch {
            errorMessage = "소리 장치를 켤 수 없어요"
            return
        }
        let at = host ?? (mach_absolute_time() + AVAudioTime.hostTime(forSeconds: Deck.startLead))
        startFrame = frame
        currentTime = Double(frame) / sampleRate
        schedule(from: frame)
        if justStarted {
            // 막 켠 엔진은 시각 지정이 정확하지 않아 바로 틀고, 재생기가 움직이기 시작하면 기준을 다시 잡는다
            player.play()
            anchorFromRenderer = true
        } else {
            player.play(at: AVAudioTime(hostTime: at))
            anchorFromRenderer = false
        }
        setAnchor(frame: Double(frame), host: at)
        anchorRate = playbackRate
        isPlaying = true
        startTimer()
    }

    private func setAnchor(frame: Double, host: UInt64) {
        anchorFrame = frame
        anchorHost = host
        if let c = AudioEngine.shared.renderedSeconds(atHost: host) {
            anchorClock = c
            anchorOnEngineClock = true
        } else {
            anchorOnEngineClock = false
        }
    }

    /// 화면 갱신 때마다: 엔진을 막 켜서 시작했으면 재생기가 실제로 내보낸 양으로 기준을 잡고(한 번만),
    /// 벽시계로 세던 기준이면 엔진 시계가 돌기 시작한 뒤 엔진 시계로 옮긴다.
    private func calibrateAnchorIfNeeded() {
        if anchorFromRenderer {
            guard let nodeTime = player.lastRenderTime, nodeTime.isHostTimeValid,
                  let playerTime = player.playerTime(forNodeTime: nodeTime), playerTime.sampleTime > 0 else { return }
            setAnchor(frame: Double(startFrame + playerTime.sampleTime), host: nodeTime.hostTime)
            anchorRate = playbackRate
            anchorFromRenderer = false
        } else if !anchorOnEngineClock {
            let now = mach_absolute_time()
            guard now >= anchorHost else { return }
            setAnchor(frame: frame(atHost: now), host: now)
        }
    }

    /// 기준(anchor)으로 셈한 host 시각의 위치(프레임). 시작 전이면 시작 위치.
    private func frame(atHost host: UInt64) -> Double {
        let dt: Double
        if anchorOnEngineClock, let c = AudioEngine.shared.renderedSeconds(atHost: host) {
            dt = c - anchorClock
        } else {
            dt = AVAudioTime.seconds(forHostTime: host) - AVAudioTime.seconds(forHostTime: anchorHost)
        }
        let f = anchorFrame + max(0, dt) * sampleRate * anchorRate
        return min(f, Double(file?.length ?? 0))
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
        guard isPlaying else { return startFrame }
        return AVAudioFramePosition(frame(atHost: mach_absolute_time()))
    }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying else { return }
                self.calibrateAnchorIfNeeded()
                self.currentTime = Double(self.currentFrame()) / self.sampleRate
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
