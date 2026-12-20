import AVFoundation

/// 앱 전체가 함께 쓰는 소리 엔진.
/// 덱마다 한 줄(채널)을 붙인다:
/// 재생기 → 속도 → 키락 → 채널 믹서(볼륨·크로스페이더) → EQ(3밴드 + 필터 + 자동 크기) ─┬→ 모음 버스
///                                                                               └→ 에코 보내기 → 메아리 → 모음 버스
/// 모음 버스(덱·샘플러) → 소리 깨짐 막기(리미터) → 전체 믹서 → 스피커
public final class AudioEngine {
    public static let shared = AudioEngine()

    public let engine = AVAudioEngine()

    /// 덱·샘플러 소리가 모이는 곳. 여기서 리미터를 거쳐 스피커로 간다
    let masterBus = AVAudioMixerNode()
    /// 소리 깨짐 막기: 두 곡이 겹쳐 너무 커지면 순간적으로 눌러 찢어지지 않게 한다(애플 기본 피크 리미터)
    let limiter: AVAudioUnitEffect = {
        let d = AudioComponentDescription(componentType: kAudioUnitType_Effect,
                                          componentSubType: kAudioUnitSubType_PeakLimiter,
                                          componentManufacturer: kAudioUnitManufacturer_Apple,
                                          componentFlags: 0, componentFlagsMask: 0)
        return AVAudioUnitEffect(audioComponentDescription: d)
    }()
    /// 리미터에 들어가는 소리 크기(깨질 뻔했는지 보려고)
    public let masterMeter = LevelMeter(clamp: false)

    /// 소리 없는 시계: 늘 조용한 소리를 되풀이해 틀어, 엔진이 실제로 처리한 시간을 센다.
    /// 곡을 올리며 장치를 다시 이을 때 엔진이 잠깐(약 10ms) 멈추면 벽시계는 흘러도 이 시계는 같이 멈춰서,
    /// 덱 재생 위치를 이 시계로 세면 실제 나가는 소리와 어긋나지 않는다.
    private let clockPlayer = AVAudioPlayerNode()

    private init() {
        engine.attach(clockPlayer)
        engine.connect(clockPlayer, to: engine.mainMixerNode, format: busFormat)
        clockPlayer.volume = 0
        engine.attach(masterBus)
        engine.attach(limiter)
        engine.connect(masterBus, to: limiter, format: busFormat)
        engine.connect(limiter, to: engine.mainMixerNode, format: busFormat)
        setLimiter(on: true)
        masterMeter.attach(to: masterBus)
    }

    /// 리미터 켜기·끄기(끄면 소리를 그대로 통과)
    public func setLimiter(on: Bool) {
        limiter.bypass = !on
        // 빠르게 잡고(1ms) 부드럽게 놓는다(60ms). 미리 키우기 없음(0dB)
        let au = limiter.audioUnit
        AudioUnitSetParameter(au, kLimiterParam_AttackTime, kAudioUnitScope_Global, 0, 0.001, 0)
        AudioUnitSetParameter(au, kLimiterParam_DecayTime, kAudioUnitScope_Global, 0, 0.06, 0)
        AudioUnitSetParameter(au, kLimiterParam_PreGain, kAudioUnitScope_Global, 0, 0, 0)
    }

    public var isLimiterOn: Bool { !limiter.bypass }

    private func startClockIfNeeded() {
        guard engine.isRunning, !clockPlayer.isPlaying,
              let silence = AVAudioPCMBuffer(pcmFormat: busFormat, frameCapacity: 4096) else { return }
        silence.frameLength = 4096   // 새 버퍼는 0(무음)으로 채워져 있다
        clockPlayer.scheduleBuffer(silence, at: nil, options: .loops)
        clockPlayer.play()
    }

    /// 컴퓨터 시계 host 시각에 엔진이 실제로 처리했을(처리할) 시간(초). 시계가 아직 안 돌면 nil.
    func renderedSeconds(atHost host: UInt64) -> Double? {
        guard let nodeTime = clockPlayer.lastRenderTime, nodeTime.isHostTimeValid,
              let t = clockPlayer.playerTime(forNodeTime: nodeTime), t.sampleTime > 0 else { return nil }
        return Double(t.sampleTime) / t.sampleRate
            + AVAudioTime.seconds(forHostTime: host) - AVAudioTime.seconds(forHostTime: nodeTime.hostTime)
    }

    /// 채널 믹서 뒤쪽(EQ·모음 버스)은 늘 같은 형식으로 잇는다. 곡마다 다른 형식은 채널 믹서가 맞춰 준다.
    lazy var busFormat: AVAudioFormat = {
        let sr = engine.mainMixerNode.outputFormat(forBus: 0).sampleRate
        return AVAudioFormat(standardFormatWithSampleRate: sr > 0 ? sr : 44_100, channels: 2)!
    }()

    /// 재생기 → 속도(varispeed) → 키락(timePitch) → 채널 믹서 → EQ → 모음 버스,
    /// 그리고 EQ → 에코 보내기 → 메아리 → 모음 버스(곁가지: 원래 소리는 그대로 두고 메아리만 더한다)
    func attachChannel(player: AVAudioPlayerNode, varispeed: AVAudioUnitVarispeed, timePitch: AVAudioUnitTimePitch,
                       channel: AVAudioMixerNode, eq: AVAudioUnitEQ, echoSend: AVAudioMixerNode, echo: AVAudioUnitDelay) {
        for node in [player, varispeed, timePitch, channel, eq, echoSend, echo] as [AVAudioNode] { engine.attach(node) }
        connectFront(player: player, varispeed: varispeed, timePitch: timePitch, channel: channel, format: busFormat)
        engine.connect(channel, to: eq, format: busFormat)
        engine.connect(eq, to: [AVAudioConnectionPoint(node: masterBus, bus: masterBus.nextAvailableInputBus),
                                AVAudioConnectionPoint(node: echoSend, bus: 0)],
                       fromBus: 0, format: busFormat)
        engine.connect(echoSend, to: echo, format: busFormat)
        engine.connect(echo, to: masterBus, format: busFormat)
    }

    /// 곡의 형식(샘플레이트·채널)에 맞게 재생기 → 속도 → 키락 → 채널 믹서 연결을 다시 잇는다.
    func reconnect(player: AVAudioPlayerNode, varispeed: AVAudioUnitVarispeed, timePitch: AVAudioUnitTimePitch,
                   channel: AVAudioMixerNode, format: AVAudioFormat) {
        // 형식이 같으면 다시 잇지 않는다(다시 이으면 엔진이 잠깐 멈춰 다른 덱 소리가 아주 살짝 밀린다)
        if player.outputFormat(forBus: 0) == format { return }
        engine.disconnectNodeOutput(player)
        engine.disconnectNodeOutput(varispeed)
        engine.disconnectNodeOutput(timePitch)
        connectFront(player: player, varispeed: varispeed, timePitch: timePitch, channel: channel, format: format)
    }

    private func connectFront(player: AVAudioPlayerNode, varispeed: AVAudioUnitVarispeed, timePitch: AVAudioUnitTimePitch,
                              channel: AVAudioMixerNode, format: AVAudioFormat) {
        engine.connect(player, to: varispeed, format: format)
        engine.connect(varispeed, to: timePitch, format: format)
        engine.connect(timePitch, to: channel, format: format)
    }

    /// 엔진이 꺼져 있으면 켠다. 이번에 켰으면 true.
    @discardableResult
    func startIfNeeded() throws -> Bool {
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
            startClockIfNeeded()
            return true
        }
        startClockIfNeeded()
        return false
    }
}
