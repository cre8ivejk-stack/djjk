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

    /// 덱 위에 잠깐 띄우는 알림(싱크가 꺼짐·템포가 잘림·큐 저장 등). 화면이 몇 초 뒤 감춘다
    public struct Notice: Equatable, Sendable {
        public let id: Int
        public let text: String
    }
    public private(set) var notice: Notice?
    @ObservationIgnored private var noticeCount = 0

    /// 덱 위에 짧은 알림을 띄운다(같은 글이어도 새로 뜬다)
    public func announce(_ text: String) {
        noticeCount += 1
        notice = Notice(id: noticeCount, text: text)
    }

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
        didSet {
            if abs(tempoPercent) > tempoRange {
                let before = tempoPercent
                tempoPercent = min(max(tempoPercent, -tempoRange), tempoRange)
                announce(String(format: "템포 범위를 ±%d%%로 줄여서 템포가 %+.2f%% → %+.2f%%로 바뀌었어요",
                                Int(tempoRange), before, tempoPercent))
            }
        }
    }
    public static let tempoRanges: [Double] = [8, 16, 50]
    /// 키락: 켜면 템포를 바꿔도 음 높이는 그대로
    public var keyLock = false { didSet { applyRate() } }
    /// 싱크 켜짐: 다른 덱 템포를 따라간다(Mixer 가 다룬다)
    public internal(set) var isSyncOn = false

    /// 재생 속도 배율(1 = 원래 속도)
    public var playbackRate: Double { 1 + tempoPercent / 100 }
    /// 브레이크(턴테이블 세우기) 때 템포 위에 더 곱하는 속도(1 = 그대로). 자동 믹스가 쓴다.
    /// 템포·BPM 표시·싱크에는 넣지 않고 실제 재생 속도와 위치 계산에만 넣는다.
    var speedFactor: Double = 1 {
        didSet { if speedFactor != oldValue { applyRate() } }
    }
    /// 실제로 소리가 흘러가는 속도(템포 × 브레이크)
    var effectiveRate: Double { playbackRate * speedFactor }
    /// 바리스피드 장치가 낼 수 있는 가장 느린 속도
    static let minSpeedFactor = 0.25
    /// 원래 BPM
    public var bpm: Double? { beatGrid?.bpm }
    /// 지금 템포가 반영된 BPM
    public var currentBPM: Double? { beatGrid.map { $0.bpm * playbackRate } }

    // MARK: 큐·핫큐·루프

    /// 큐 위치(초). [큐] 단추로 되돌아오는 곳
    public private(set) var cuePoint: Double = 0
    public static let hotCueCount = 4
    /// 핫큐 4개(초). 비어 있으면 nil
    public private(set) var hotCues: [Double?] = Array(repeating: nil, count: Deck.hotCueCount)
    /// 지금 걸린 루프(초, 원래 곡 시간). 없으면 nil
    public private(set) var loop: LoopRegion?
    public var isLoopOn: Bool { loop != nil }
    /// 루프 길이(박). 루프가 꺼져 있어도 다음에 켤 길이로 기억한다
    public private(set) var loopBeats: Double = 4
    public static let loopBeatChoices: [Double] = [1, 2, 4, 8, 16]
    public static let loopBeatRange: ClosedRange<Double> = 0.125...32
    /// 퀀타이즈: 켜면 큐·핫큐·루프 위치를 가장 가까운 박에 맞추고, 재생 중 핫큐로 뛸 때 박 위치를 지킨다
    public var quantize = true

    /// 마지막으로 건 루프. 루프 밖으로 이동해 풀려도 남고(다음에 곡을 올리면 다시 걸림), 직접 끄면 지운다
    public private(set) var savedLoop: LoopRegion?

    /// 곡별 정보 저장소. 있으면 곡을 올릴 때 BPM·큐·핫큐·루프를 되살리고, 바뀔 때마다 저장한다
    @ObservationIgnored public var memory: TrackMemory?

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

    // MARK: 효과(필터·에코)

    /// 필터 손잡이 -1…1. 가운데(0)는 그대로, 왼쪽으로 돌리면 고음부터 걷혀 먹먹하게(저역 통과),
    /// 오른쪽으로 돌리면 저음부터 걷혀 가늘게(고역 통과).
    public var filter: Float = 0 { didSet { applyFilter() } }
    public static let filterRange: ClosedRange<Float> = -1...1

    /// 에코(메아리) 켜기. 켜는 동안 덱 소리가 박 길이에 맞춰 되풀이되고, 끄면 남은 메아리가 자연스럽게 사라진다
    public var isEchoOn = false { didSet { applyEcho() } }
    /// 메아리 간격(박). 1/2·3/4·1 박
    public var echoBeats: Double = 0.75 { didSet { applyEcho() } }
    public static let echoBeatChoices: [Double] = [0.5, 0.75, 1]
    /// 메아리가 되풀이될 때마다 남는 몫(%) — 클수록 오래 남는다
    static let echoFeedback: Float = 55
    /// 자동 믹스가 에코 아웃에 쓰는 보내기 양(0…1). 사용자가 켠 에코와 따로 다룬다
    var echoSendLevel: Float = 0 { didSet { applyEcho() } }

    // MARK: 곡마다 소리 크기 자동 맞추기

    /// 켜면 곡마다 잰 소리 크기(LUFS)를 targetLoudness 에 맞춰 키우거나 줄인다(Mixer 가 두 덱을 함께 정함)
    public var autoGainOn = true { didSet { applyAutoGain(ramp: true) } }
    /// 이 곡의 소리 크기(LUFS). 파형 분석이 끝나거나 저장된 값이 있으면 채워진다
    public private(set) var loudness: Double?
    /// 지금 자동으로 더하거나 뺀 크기(dB). 꺼졌거나 모르면 0
    public var autoGainDB: Float {
        guard autoGainOn, let l = loudness else { return 0 }
        return Deck.autoGain(forLoudness: l)
    }
    /// 맞출 크기(LUFS)
    public static let targetLoudness = -12.0
    /// 자동으로 키우는 최대(dB)·줄이는 최대(dB)
    public static let autoGainRange: ClosedRange<Float> = -12...6

    /// 이 크기(LUFS)의 곡에 더할 dB
    public static func autoGain(forLoudness l: Double) -> Float {
        guard l.isFinite else { return 0 }
        return min(max(Float(targetLoudness - l), autoGainRange.lowerBound), autoGainRange.upperBound)
    }

    /// 크로스페이더가 이 덱에 주는 몫 0…1 (Mixer 가 정한다)
    public internal(set) var crossfaderGain: Float = 1 { didSet { applyGain() } }

    /// 실제로 나가는 소리 크기 = 볼륨 × 크로스페이더 몫
    public var outputGain: Float { channel.outputVolume }

    /// 믹서 화면의 소리 크기 막대. startMetering() 을 불러야 움직인다
    @ObservationIgnored public let meter = LevelMeter()

    /// 볼륨·EQ 뒤에서 나가는 소리 크기 재기를 시작한다(앱 화면에서 한 번 부른다)
    public func startMetering() {
        meter.attach(to: eq)
    }

    @ObservationIgnored private let player = AVAudioPlayerNode()
    /// 키락 끔: 속도와 음 높이가 함께 바뀜(레코드판처럼)
    @ObservationIgnored private let varispeed = AVAudioUnitVarispeed()
    /// 키락 켬: 음 높이는 두고 속도만 바꿈
    @ObservationIgnored let timePitch = AVAudioUnitTimePitch()   // 시험에서 나가는 소리를 엿듣는 데 씀
    @ObservationIgnored private let channel = AVAudioMixerNode()
    /// 0~2: 저음·중음·고음, 3~4: 필터 저역 통과(두 겹), 5~6: 필터 고역 통과(두 겹). 전체 크기(globalGain)는 자동 크기
    @ObservationIgnored private let eq = AVAudioUnitEQ(numberOfBands: 7)
    /// 시험에서 EQ·필터 뒤 소리를 엿듣는 데 씀
    var eqNode: AVAudioNode { eq }
    /// 에코로 보내는 양(곁가지). 0 이면 메아리에 새 소리가 안 들어가고 남은 메아리만 사라진다
    @ObservationIgnored private let echoSend = AVAudioMixerNode()
    @ObservationIgnored let echo = AVAudioUnitDelay()
    @ObservationIgnored private var gainRampTask: Task<Void, Never>?
    @ObservationIgnored private var file: AVAudioFile?
    @ObservationIgnored private lazy var feeder: PlaybackFeeder = {
        let f = PlaybackFeeder(player: player)
        f.onFinished = { [weak self] token in
            Task { @MainActor in self?.playbackFinished(token: token) }
        }
        return f
    }()
    @ObservationIgnored private var sampleRate: Double = 44_100
    /// 마지막으로 재생을 시작(또는 멈춤)한 위치(프레임)
    @ObservationIgnored private var startFrame: AVAudioFramePosition = 0
    /// 재생 위치 계산 기준: 컴퓨터 시계 anchorHost 시각(= 엔진 시계 anchorClock)에 재생기가 anchorL 만큼 흘려보냈고,
    /// 그 뒤로 anchorRate 배속. 엔진 시계(실제로 처리한 시간)로 세서 엔진이 잠깐 멈춰도 소리와 어긋나지 않는다.
    /// 흘려보낸 양을 곡 위치로 바꾸는 것은 feeder 의 조각 기록으로 한다(루프로 되감아도 맞게).
    /// (키락 장치는 소리를 미리 당겨 가서 재생기 숫자로는 위치를 알 수 없어 이렇게 직접 센다)
    @ObservationIgnored private var anchorL: Double = 0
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
        echo.wetDryMix = 100          // 곁가지라 메아리만 낸다(원래 소리는 EQ 에서 바로 감)
        echo.feedback = Deck.echoFeedback
        echo.lowPassCutoff = 7_000    // 되풀이될수록 조금씩 먹먹해지게
        echoSend.outputVolume = 0
        AudioEngine.shared.attachChannel(player: player, varispeed: varispeed, timePitch: timePitch,
                                         channel: channel, eq: eq, echoSend: echoSend, echo: echo)
        applyGain()
        applyRate()
        applyFilter()
        applyEcho()
        // 소리 엔진을 미리 켜 둔다. 막 켠 엔진은 정해 준 시각에 정확히 시작하지 않아서(싱크가 틀어짐)
        _ = try? AudioEngine.shared.startIfNeeded()
    }

    private func applyRate() {
        // 재생 중이면 지금까지 온 위치를 옛 배속으로 셈해 두고 새 배속으로 이어 센다
        // (시작 시각을 기다리는 중이면 기준은 그대로 두고 배속만 바꾼다)
        let now = mach_absolute_time()
        if isPlaying, now > anchorHost {
            setAnchor(l: playedL(atHost: now), host: now)
        }
        anchorRate = effectiveRate
        let r = Float(effectiveRate)
        defer { updateEchoTime() }
        if keyLock {
            // 키락은 템포에만. 브레이크 몫은 바리스피드로 보내 턴테이블처럼 음도 함께 내려가게
            varispeed.rate = Float(speedFactor)
            timePitch.rate = Float(playbackRate)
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
        updateEchoTime()
        if let grid, let url = fileURL {
            memory?.update(url) { $0.setBeatGrid(grid) }
            onBeatGridChanged?(url, grid)
        }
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
        for i in 3...4 { eq.bands[i].filterType = .lowPass; eq.bands[i].frequency = 20_000; eq.bands[i].bypass = true }
        for i in 5...6 { eq.bands[i].filterType = .highPass; eq.bands[i].frequency = 20; eq.bands[i].bypass = true }
        eq.globalGain = 0
    }

    /// 필터 손잡이 값 → (저역 통과 기준 주파수, 고역 통과 기준 주파수). 해당 없으면 nil.
    /// 왼쪽 끝 약 180Hz(저음만 남음), 오른쪽 끝 약 7kHz(고음만 남음), 그 사이는 귀에 고르게 들리도록 로그 간격
    public static func filterFrequencies(_ x: Float) -> (lowPass: Double?, highPass: Double?) {
        let v = Double(min(max(x, -1), 1))
        if abs(v) < 0.02 { return (nil, nil) }
        if v < 0 { return (20_000 * pow(180.0 / 20_000, -v), nil) }
        return (nil, 25 * pow(7_000.0 / 25, v))
    }

    private func applyFilter() {
        let (lp, hp) = Deck.filterFrequencies(filter)
        let nyquistSafe = AudioEngine.shared.busFormat.sampleRate * 0.45
        for i in 3...4 {
            eq.bands[i].bypass = lp == nil
            if let lp { eq.bands[i].frequency = Float(min(lp, nyquistSafe)) }
        }
        for i in 5...6 {
            eq.bands[i].bypass = hp == nil
            if let hp { eq.bands[i].frequency = Float(min(hp, nyquistSafe)) }
        }
    }

    /// 에코 보내기 양 = 사용자가 켠 에코(1) 또는 자동 믹스가 정한 양 중 큰 쪽
    private func applyEcho() {
        echoSend.outputVolume = isEchoOn ? 1 : min(max(echoSendLevel, 0), 1)
        updateEchoTime()
    }

    /// 메아리 간격을 지금 빠르기의 박 길이에 맞춘다(BPM 을 모르면 120 BPM 으로 봄). 장치 한도 2초
    private func updateEchoTime() {
        let beat = 60 / (currentBPM ?? 120)
        echo.delayTime = min(max(beat * echoBeats, 0.02), 2)
    }

    /// 메아리 간격을 정해 둔다(자동 믹스의 에코 아웃용)
    func setEchoBeats(_ beats: Double) {
        if echoBeats != beats { echoBeats = beats }
    }

    /// 자동 크기: EQ 의 전체 크기로 더하거나 뺀다. 재생 중 값이 바뀌면 0.3초 동안 천천히 옮긴다(툭 튀지 않게)
    private func applyAutoGain(ramp: Bool) {
        let target = autoGainDB
        gainRampTask?.cancel()
        let start = eq.globalGain
        guard ramp, isPlaying, abs(target - start) > 0.1 else { eq.globalGain = target; return }
        gainRampTask = Task { @MainActor [weak self] in
            let steps = 15
            for i in 1...steps {
                try? await Task.sleep(for: .milliseconds(20))
                guard let self, !Task.isCancelled else { return }
                self.eq.globalGain = start + (target - start) * Float(i) / Float(steps)
            }
        }
    }

    private func setLoudness(_ l: Double?) {
        loudness = l
        applyAutoGain(ramp: true)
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

    /// 곡을 올린다. knownBeatGrid 가 있거나(곡 목록에서 이미 분석함) 저장된 BPM 이 있으면 다시 분석하지 않는다.
    /// 저장소에 이 곡의 큐·핫큐·루프가 있으면 되살리고 큐 자리에 선다.
    public func load(url: URL, title: String? = nil, artist: String? = nil, knownBeatGrid: BeatGrid? = nil) {
        stopPlayer()
        loadToken += 1
        let token = loadToken
        let saved = memory?.saved(for: url)
        let knownBeatGrid = knownBeatGrid ?? saved?.beatGrid
        do {
            let f = try AVAudioFile(forReading: url)
            file = f
            feeder.setFile(f)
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
            resetCues()
            if let saved { restore(saved) }
            // 저장해 둔 소리 크기가 있으면 바로 맞추고, 없으면 파형 분석이 끝날 때 맞춘다
            setLoudness(saved?.loudness.flatMap { $0.isFinite ? $0 : nil })
        } catch {
            file = nil
            feeder.setFile(nil)
            resetCues()
            fileURL = nil
            self.title = nil
            self.artist = nil
            duration = 0
            currentTime = 0
            waveform = nil
            beatGrid = nil
            isAnalyzingBPM = false
            setLoudness(nil)
            errorMessage = "이 파일은 열 수 없어요: \(url.lastPathComponent)"
            onTempoInputsChanged?()
            return
        }

        if let knownBeatGrid {
            beatGrid = knownBeatGrid
            isAnalyzingBPM = false
            updateEchoTime()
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
            if let l = result?.loudness {
                if self.loudness.map({ abs($0 - l) > 0.05 }) ?? true { self.setLoudness(l) }
                self.memory?.update(url) { $0.loudness = l }
            }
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
        exitLoopIfOutside(0)
        startFrame = 0
        currentTime = 0
    }

    /// 곡 안의 원하는 시각(초)으로 이동한다. 재생 중이면 그 자리부터 계속 재생.
    /// 걸린 루프 밖으로 가면 루프는 풀린다.
    public func seek(to seconds: Double) {
        guard let file else { return }
        let clamped = min(max(0, seconds), duration)
        let frame = min(AVAudioFramePosition(clamped * sampleRate), file.length)
        exitLoopIfOutside(Double(frame) / sampleRate)
        if isPlaying {
            start(fromFrame: frame, atHostTime: nil)
        } else {
            startFrame = frame
            currentTime = Double(frame) / sampleRate
        }
    }

    // MARK: 큐

    /// [큐] 단추. 재생 중이면 큐 위치로 돌아가 멈추고, 멈춰 있으면 지금 자리를 큐 위치로 정한다
    /// (퀀타이즈가 켜져 있으면 가장 가까운 박으로 맞추고 그 자리로 옮긴다).
    public func cue() {
        guard isLoaded else { return }
        if isPlaying {
            stopPlayer()
            exitLoopIfOutside(cuePoint)
            moveStopped(to: cuePoint)
        } else {
            let here = Double(startFrame) / sampleRate
            let before = cuePoint
            cuePoint = snapToBeat(here)
            moveStopped(to: cuePoint)
            saveCues()
            if abs(cuePoint - before) > 0.01 {
                announce("큐 자리를 \(formatTime(cuePoint))로 저장했어요")
            }
        }
    }

    // MARK: 핫큐

    /// 지금 자리를 핫큐 index 에 저장한다(퀀타이즈면 가장 가까운 박으로).
    public func setHotCue(_ index: Int) {
        guard isLoaded, hotCues.indices.contains(index) else { return }
        hotCues[index] = snapToBeat(preciseTime)
        saveCues()
    }

    public func clearHotCue(_ index: Int) {
        guard hotCues.indices.contains(index) else { return }
        hotCues[index] = nil
        saveCues()
    }

    /// 곡의 seconds 위치로 뛴다. 재생 중이고 퀀타이즈가 켜져 있으면 박 안의 위치(위상)를 그대로 지켜서
    /// 싱크 맞춘 다른 덱과 박이 어긋나지 않게 한다. 멈춰 있으면 그 자리로 옮기기만 한다.
    public func jump(to seconds: Double) {
        guard let file else { return }
        guard isPlaying else { seek(to: seconds); return }
        let host = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: Deck.startLead)
        var target = seconds
        if quantize, let g = beatGrid {
            var d = g.phase(at: position(atHostTime: host)) - g.phase(at: seconds)
            d -= d.rounded()
            target += d * g.beatLength
            if target < 0 { target += g.beatLength }
        }
        target = min(max(0, target), duration)
        exitLoopIfOutside(target)
        start(fromFrame: min(AVAudioFramePosition(target * sampleRate), file.length), atHostTime: host)
    }

    // MARK: 루프

    /// 박 수에 맞는 루프 단추: 루프가 꺼져 있으면 그 길이로 켜고, 같은 길이로 켜져 있으면 끄고,
    /// 다른 길이로 켜져 있으면 길이만 바꾼다.
    public func beatLoop(_ beats: Double) {
        if let loop, abs(loop.beats - beats) < 1e-9 { exitLoop() } else { setLoop(beats: beats) }
    }

    /// 루프 켜기·끄기(지금 정해 둔 길이로)
    public func toggleLoop() {
        isLoopOn ? exitLoop() : setLoop(beats: loopBeats)
    }

    public func halveLoop() { setLoopLength(loopBeats / 2) }
    public func doubleLoop() { setLoopLength(loopBeats * 2) }

    /// 루프를 푼다(사용자가 직접 끔). 소리는 끊기지 않고 그대로 앞으로 이어진다. 저장된 루프도 지운다.
    /// 걸린 루프만 풀고 저장된 루프는 남긴다(자동 믹스가 곡을 들일 때)
    public func releaseLoop() {
        deactivateLoop()
    }

    public func exitLoop() {
        guard loop != nil || savedLoop != nil else { return }
        savedLoop = nil
        deactivateLoop()
        saveCues()
    }

    /// 걸린 루프만 푼다(저장된 루프는 남김)
    private func deactivateLoop() {
        guard loop != nil else { return }
        loop = nil
        feeder.setLoop(nil, seamless: false)
    }

    /// 루프 길이만 바꾼다(켜져 있으면 시작은 그대로 두고 끝을 옮김).
    private func setLoopLength(_ beats: Double) {
        let b = min(max(beats, Deck.loopBeatRange.lowerBound), Deck.loopBeatRange.upperBound)
        if isLoopOn { setLoop(beats: b) } else {
            loopBeats = b
            saveCues()
            let text = b < 1 ? "1/\(Int((1 / b).rounded()))" : "\(Int(b))"
            announce("루프를 켜면 \(text)박으로 걸려요")
        }
    }

    /// beats 박 길이의 루프를 건다. 이미 걸려 있으면 시작은 두고 길이만 바꾸고,
    /// 새로 걸 때는 지금 자리 바로 앞의 박(퀀타이즈 켬)에서 시작한다.
    public func setLoop(beats: Double) {
        guard let file, duration > 0 else { return }
        let b = min(max(beats, Deck.loopBeatRange.lowerBound), Deck.loopBeatRange.upperBound)
        let beatLen = beatGrid?.beatLength ?? 0.5     // 박자를 모르면 120 BPM 으로 본다
        let len = b * beatLen
        let host = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: Deck.startLead)
        let now = position(atHostTime: host)

        let start: Double
        if let current = loop {
            start = current.start
        } else if quantize, let g = beatGrid {
            var s = g.firstBeat + ((now - g.firstBeat) / beatLen).rounded(.down) * beatLen
            if len < beatLen { s += ((now - s) / len).rounded(.down) * len }   // 한 박보다 짧으면 잘게 나눈 칸에 맞춤
            start = max(0, s)
        } else {
            start = now
        }
        let end = min(start + len, duration)
        guard end - start > 0.005 else { return }
        let region = LoopRegion(start: start, end: end, beats: b)
        let wasOn = loop != nil
        if !wasOn && beatGrid == nil {
            announce("박자를 못 찾은 곡이라 120 BPM 기준으로 루프를 걸었어요")
        }
        loop = region
        savedLoop = region
        loopBeats = b
        saveCues()
        let fl = PlaybackFeeder.Loop(start: AVAudioFramePosition(start * sampleRate),
                                     end: min(AVAudioFramePosition(end * sampleRate), file.length))

        if !isPlaying {
            feeder.setLoop(fl, seamless: false)
            // 멈춘 자리가 새 루프 끝보다 뒤면 루프 안으로 접어 넣는다
            let here = Double(startFrame) / sampleRate
            if here >= end { moveStopped(to: region.wrap(here)) }
            return
        }
        if wasOn {
            // 재생 중 길이만 바꿈(÷2·×2·다른 박): 넣어 둔 소리가 새 끝을 넘었으면 그 자리부터 새로 넣는다
            feeder.setLoop(fl, seamless: false)
            if now >= end || feeder.writtenFrame > fl.end {
                play(from: region.wrap(now), atHostTime: host)
            }
            return
        }
        if feeder.setLoop(fl, seamless: true) { return }
        // 루프 끝이 이미 재생기에 넣어 둔 소리보다 앞이면(아주 짧은 루프 등) 그 시각부터 새로 넣는다
        feeder.setLoop(fl, seamless: false)
        play(from: region.wrap(now), atHostTime: host)
    }

    /// 루프 밖으로 가면 루프를 푼다
    private func exitLoopIfOutside(_ seconds: Double) {
        if let loop, !(seconds >= loop.start - 0.001 && seconds < loop.end) { deactivateLoop() }
    }

    private func resetCues() {
        cuePoint = 0
        hotCues = Array(repeating: nil, count: Deck.hotCueCount)
        loop = nil
        savedLoop = nil
        feeder.setLoop(nil, seamless: false)
    }

    /// 저장해 둔 큐·핫큐·루프를 되살린다(곡을 막 올린 뒤, 멈춘 상태에서). 큐 자리로 옮기고,
    /// 루프는 큐 자리보다 뒤에 있으면 걸어 둔다(재생하다 그곳에 닿으면 되풀이). 앞에 있으면 저장만 해 둔다.
    private func restore(_ s: SavedTrack) {
        func clamp(_ t: Double) -> Double? { t.isFinite ? min(max(0, t), duration) : nil }
        if let c = s.cuePoint.flatMap(clamp) { cuePoint = c }
        if let h = s.hotCues {
            for i in hotCues.indices where i < h.count { hotCues[i] = h[i].flatMap(clamp) }
        }
        if let b = s.loopBeats, b.isFinite {
            loopBeats = min(max(b, Deck.loopBeatRange.lowerBound), Deck.loopBeatRange.upperBound)
        }
        if let l = s.loop, l.start.isFinite, l.end.isFinite, l.start >= 0, l.start < duration,
           let file {
            let region = LoopRegion(start: l.start, end: min(l.end, duration), beats: l.beats)
            if region.length > 0.005 {
                savedLoop = region
                if cuePoint < region.end {
                    loop = region
                    feeder.setLoop(PlaybackFeeder.Loop(start: AVAudioFramePosition(region.start * sampleRate),
                                                       end: min(AVAudioFramePosition(region.end * sampleRate), file.length)),
                                   seamless: false)
                }
            }
        }
        moveStopped(to: cuePoint)
    }

    /// 지금 큐·핫큐·루프를 저장소에 적는다
    private func saveCues() {
        guard let memory, let url = fileURL else { return }
        let cue = cuePoint, hot = hotCues, beats = loopBeats, sl = savedLoop
        memory.update(url) {
            $0.cuePoint = cue
            $0.hotCues = hot
            $0.loopBeats = beats
            $0.loop = sl.map(SavedLoop.init)
        }
    }

    /// 멈춘 상태에서 위치만 옮긴다
    private func moveStopped(to seconds: Double) {
        let frame = min(AVAudioFramePosition(min(max(0, seconds), duration) * sampleRate), file?.length ?? 0)
        startFrame = frame
        currentTime = Double(frame) / sampleRate
    }

    /// 퀀타이즈가 켜져 있고 박자를 알면 가장 가까운 박으로
    func snapToBeat(_ seconds: Double) -> Double {
        guard quantize, let g = beatGrid else { return seconds }
        let s = g.firstBeat + ((seconds - g.firstBeat) / g.beatLength).rounded() * g.beatLength
        return min(max(0, s), duration)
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
        return feeder.frame(forL: Double(max(0, playerTime.sampleTime))) / sampleRate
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
        setAnchor(l: 0, host: at)
        anchorRate = effectiveRate
        isPlaying = true
        startTimer()
    }

    private func setAnchor(l: Double, host: UInt64) {
        anchorL = l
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
            setAnchor(l: Double(playerTime.sampleTime), host: nodeTime.hostTime)
            anchorRate = effectiveRate
            anchorFromRenderer = false
        } else if !anchorOnEngineClock {
            let now = mach_absolute_time()
            guard now >= anchorHost else { return }
            setAnchor(l: playedL(atHost: now), host: now)
        }
    }

    /// 기준(anchor)으로 셈한 host 시각까지 재생기가 흘려보낸 양(프레임). 시작 전이면 0 쪽.
    private func playedL(atHost host: UInt64) -> Double {
        let dt: Double
        if anchorOnEngineClock, let c = AudioEngine.shared.renderedSeconds(atHost: host) {
            dt = c - anchorClock
        } else {
            dt = AVAudioTime.seconds(forHostTime: host) - AVAudioTime.seconds(forHostTime: anchorHost)
        }
        return anchorL + max(0, dt) * sampleRate * anchorRate
    }

    /// host 시각의 곡 위치(프레임). 루프로 되감은 것까지 반영한다.
    private func frame(atHost host: UInt64) -> Double {
        min(feeder.frame(forL: playedL(atHost: host)), Double(file?.length ?? 0))
    }

    // MARK: 내부

    private func schedule(from frame: AVAudioFramePosition) {
        guard file != nil else { return }
        feeder.invalidate()
        player.stop()
        scheduleToken = feeder.reset(from: frame)
    }

    private func playbackFinished(token: Int) {
        guard token == scheduleToken, isPlaying else { return }
        stopPlayer()
        startFrame = file?.length ?? 0
        currentTime = duration
    }

    private func stopPlayer() {
        feeder.invalidate()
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

/// 걸린 루프 구간(초, 원래 곡 시간)
public struct LoopRegion: Equatable, Sendable {
    public var start: Double
    public var end: Double
    /// 길이(박)
    public var beats: Double
    public var length: Double { end - start }

    /// 루프 끝을 넘은 시각을 루프 안으로 접어 넣는다
    public func wrap(_ t: Double) -> Double {
        guard t >= end, length > 0 else { return t }
        return start + (t - start).truncatingRemainder(dividingBy: length)
    }
}
