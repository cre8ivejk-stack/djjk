import AVFoundation

/// 덱에서 나가는 소리 크기(0…1) 막대용 측정기.
/// 소리 처리 쪽에서 값을 쓰고 화면이 읽는다. 갑자기 커지면 바로 오르고, 줄면 천천히 내려간다.
public final class LevelMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Float = 0
    private var attached = false

    public init() {}

    /// 지금 소리 크기(0…1, 1 이 가장 큼)
    public var level: Float {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func push(_ peak: Float) {
        lock.lock()
        value = max(min(peak, 1), value * 0.75)
        lock.unlock()
    }

    /// node 의 나가는 소리를 엿들어 크기를 잰다. 한 번만 붙는다.
    func attach(to node: AVAudioNode) {
        lock.lock()
        let already = attached
        attached = true
        lock.unlock()
        guard !already else { return }
        node.installTap(onBus: 0, bufferSize: 1024, format: nil) { [self] buf, _ in
            guard let data = buf.floatChannelData else { return }
            let frames = Int(buf.frameLength)
            var m: Float = 0
            for c in 0..<Int(buf.format.channelCount) {
                let ch = data[c]
                for i in 0..<frames {
                    let s = abs(ch[i])
                    if s > m { m = s }
                }
            }
            push(m)
        }
    }
}
