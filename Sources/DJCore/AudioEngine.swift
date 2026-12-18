import AVFoundation

/// 앱 전체가 함께 쓰는 소리 엔진.
/// 덱마다 한 줄(채널)을 붙인다: 재생기 → 채널 믹서(볼륨·크로스페이더) → 3밴드 EQ → 전체 믹서 → 스피커
public final class AudioEngine {
    public static let shared = AudioEngine()

    public let engine = AVAudioEngine()

    private init() {}

    /// 채널 믹서 뒤쪽(EQ·전체 믹서)은 늘 같은 형식으로 잇는다. 곡마다 다른 형식은 채널 믹서가 맞춰 준다.
    private lazy var busFormat: AVAudioFormat = {
        let sr = engine.mainMixerNode.outputFormat(forBus: 0).sampleRate
        return AVAudioFormat(standardFormatWithSampleRate: sr > 0 ? sr : 44_100, channels: 2)!
    }()

    func attachChannel(player: AVAudioPlayerNode, channel: AVAudioMixerNode, eq: AVAudioUnitEQ) {
        engine.attach(player)
        engine.attach(channel)
        engine.attach(eq)
        engine.connect(player, to: channel, format: nil)
        engine.connect(channel, to: eq, format: busFormat)
        engine.connect(eq, to: engine.mainMixerNode, format: busFormat)
    }

    /// 곡의 형식(샘플레이트·채널)에 맞게 재생기 → 채널 믹서 연결을 다시 잇는다.
    func reconnect(_ player: AVAudioPlayerNode, to channel: AVAudioMixerNode, format: AVAudioFormat) {
        engine.disconnectNodeOutput(player)
        engine.connect(player, to: channel, format: format)
    }

    func startIfNeeded() throws {
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }
}
