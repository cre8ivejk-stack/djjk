import AVFoundation

/// 앱 전체가 함께 쓰는 소리 엔진. 덱마다 재생기(플레이어 노드)를 붙여 쓴다.
/// 다음 단계에서 덱 B·EQ·크로스페이더가 이 엔진에 더해진다.
public final class AudioEngine {
    public static let shared = AudioEngine()

    public let engine = AVAudioEngine()

    private init() {}

    func attach(_ node: AVAudioPlayerNode) {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: nil)
    }

    /// 곡의 형식(샘플레이트·채널)에 맞게 재생기 연결을 다시 잇는다.
    func reconnect(_ node: AVAudioPlayerNode, format: AVAudioFormat) {
        engine.disconnectNodeOutput(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    func startIfNeeded() throws {
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }
}
