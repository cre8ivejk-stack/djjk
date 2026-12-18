import AVFoundation

/// 앱 전체가 함께 쓰는 소리 엔진.
/// 덱마다 한 줄(채널)을 붙인다: 재생기 → 채널 믹서(볼륨·크로스페이더) → 3밴드 EQ → 전체 믹서 → 스피커
public final class AudioEngine {
    public static let shared = AudioEngine()

    public let engine = AVAudioEngine()

    /// 소리 없는 시계: 늘 조용한 소리를 되풀이해 틀어, 엔진이 실제로 처리한 시간을 센다.
    /// 곡을 올리며 장치를 다시 이을 때 엔진이 잠깐(약 10ms) 멈추면 벽시계는 흘러도 이 시계는 같이 멈춰서,
    /// 덱 재생 위치를 이 시계로 세면 실제 나가는 소리와 어긋나지 않는다.
    private let clockPlayer = AVAudioPlayerNode()

    private init() {
        engine.attach(clockPlayer)
        engine.connect(clockPlayer, to: engine.mainMixerNode, format: busFormat)
        clockPlayer.volume = 0
    }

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

    /// 채널 믹서 뒤쪽(EQ·전체 믹서)은 늘 같은 형식으로 잇는다. 곡마다 다른 형식은 채널 믹서가 맞춰 준다.
    private lazy var busFormat: AVAudioFormat = {
        let sr = engine.mainMixerNode.outputFormat(forBus: 0).sampleRate
        return AVAudioFormat(standardFormatWithSampleRate: sr > 0 ? sr : 44_100, channels: 2)!
    }()

    /// 재생기 → 속도(varispeed) → 키락(timePitch) → 채널 믹서 → EQ → 전체 믹서
    func attachChannel(player: AVAudioPlayerNode, varispeed: AVAudioUnitVarispeed, timePitch: AVAudioUnitTimePitch,
                       channel: AVAudioMixerNode, eq: AVAudioUnitEQ) {
        for node in [player, varispeed, timePitch, channel, eq] as [AVAudioNode] { engine.attach(node) }
        connectFront(player: player, varispeed: varispeed, timePitch: timePitch, channel: channel, format: busFormat)
        engine.connect(channel, to: eq, format: busFormat)
        engine.connect(eq, to: engine.mainMixerNode, format: busFormat)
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
