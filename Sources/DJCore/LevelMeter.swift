import AVFoundation
import QuartzCore

/// 덱에서 나가는 소리 크기(0…1) 막대용 측정기.
/// 소리 처리 쪽에서 값을 쓰고 화면이 읽는다. 갑자기 커지면 바로 오르고, 줄면 천천히 내려간다.
public final class LevelMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Float = 0
    private var attached = false
    private let clamp: Bool
    /// 마지막으로 1(0 dB)을 넘은 시각
    private var lastOver: CFTimeInterval = 0

    /// clamp 가 false 면 1 을 넘는 값도 그대로 둔다(깨질 뻔한 소리 알아보기용)
    public init(clamp: Bool = true) {
        self.clamp = clamp
    }

    /// 지금 소리 크기(0…1, 1 이 가장 큼)
    public var level: Float {
        lock.lock(); defer { lock.unlock() }
        return clamp ? value : min(value, 1)
    }

    /// 최근 seconds 초 안에 소리가 1(0 dB)을 넘었는지 — 리미터가 눌러 준 순간
    public func wasOver(within seconds: Double = 0.4) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return lastOver > 0 && CACurrentMediaTime() - lastOver < seconds
    }

    func push(_ peak: Float) {
        lock.lock()
        if peak > 1.0 { lastOver = CACurrentMediaTime() }
        let p = clamp ? min(peak, 1) : peak
        value = max(p, value * 0.75)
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
            push(LevelMeter.peak(of: buf))
        }
    }

    static func peak(of buf: AVAudioPCMBuffer) -> Float {
        guard let data = buf.floatChannelData else { return 0 }
        let frames = Int(buf.frameLength)
        var m: Float = 0
        for c in 0..<Int(buf.format.channelCount) {
            let ch = data[c]
            for i in 0..<frames {
                let s = abs(ch[i])
                if s > m { m = s }
            }
        }
        return m
    }
}
