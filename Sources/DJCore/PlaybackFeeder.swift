import AVFoundation

/// 재생기에 곡을 조금씩(한 조각 약 0.05초) 이어 넣는다.
/// 곡을 통째로 넣으면 루프를 켜거나 끌 때 재생기를 멈췄다 다시 틀어야 해서 소리가 잠깐 끊긴다.
/// 조금씩 넣으면 아직 넣지 않은 뒤쪽만 바꾸면 되므로, 루프 되감기·켜기·끄기가 끊김 없이 이어진다.
///
/// "흘려보낸 양(L)" — 재생을 시작한 뒤 재생기가 내보낸 프레임 수. 루프로 같은 곳을 되풀이해도 계속 늘어난다.
/// 어느 L 에 곡의 어디가 나가는지는 넣은 조각 기록(pieces)으로 안다.
///
/// 채우는 때: 짧은 간격(10ms)마다 재생기가 내보낸 양을 보고, 그보다 horizon(약 0.2초) 앞까지만 채운다.
/// (재생기의 "다 썼다" 알림은 실제 재생보다 훨씬 일찍 와서, 그걸로 채우면 너무 멀리까지 넣어 버린다.
///  또 그 알림 안에서 재생기에 조각을 넣으면 재생기가 스스로를 기다리며 멈춰 버린다)
final class PlaybackFeeder: @unchecked Sendable {
    struct Piece { let l: Int64; let frame: Int64; let count: Int64 }
    struct Loop: Equatable { let start: Int64; let end: Int64 }

    /// 한 조각 길이(프레임)
    static let chunk: Int64 = 2048
    /// 재생기가 내보낸 곳보다 이만큼(초) 앞까지 미리 넣어 둔다. 이보다 뒤에 있는 루프 끝은 끊김 없이 바뀐다.
    static let horizon = 0.2

    /// 상태(조각 기록 등)를 지키는 잠금. 쥔 채로 재생기를 부르지 않는다
    private let lock = NSLock()
    /// 재생기에 조각을 넣는 순서를 지키는 잠금
    private let scheduleLock = NSLock()
    private let queue = DispatchQueue(label: "djjk.feeder", qos: .userInteractive)
    private var timer: DispatchSourceTimer?

    private let player: AVAudioPlayerNode
    private var file: AVAudioFile?
    private var length: Int64 = 0
    private var sampleRate: Double = 44_100
    private var token = 0
    private var active = false
    private var writeL: Int64 = 0
    private var writeFrame: Int64 = 0
    private var finished = false
    private var pieces: [Piece] = []
    private var loop: Loop?
    /// 마지막 조각까지 다 나갔을 때(재생 번호를 넘겨 준다)
    var onFinished: (@Sendable (Int) -> Void)?

    init(player: AVAudioPlayerNode) {
        self.player = player
    }

    deinit { timer?.cancel() }

    func setFile(_ f: AVAudioFile?) {
        lock.lock(); defer { lock.unlock() }
        token += 1
        active = false
        file = f
        length = f?.length ?? 0
        sampleRate = f?.processingFormat.sampleRate ?? 44_100
        pieces = []
        loop = nil
    }

    /// 채우기를 멈춘다. 재생기를 멈추기 전에 부른다.
    func invalidate() {
        lock.lock(); token += 1; active = false; lock.unlock()
    }

    /// frame 위치부터 새로 채운다. 이번 재생 번호를 돌려준다.
    func reset(from frame: Int64) -> Int {
        scheduleLock.lock(); defer { scheduleLock.unlock() }
        lock.lock()
        token += 1
        let t = token
        active = true
        writeL = 0
        writeFrame = min(max(0, frame), length)
        finished = false
        pieces = [Piece(l: 0, frame: writeFrame, count: 0)]
        let plan = planLocked(playedL: 0)
        let f = file
        lock.unlock()
        // 앞 재생 중에 끼어든 조각이 있으면 비운다
        player.stop()
        if let f { send(plan, file: f, token: t) }
        startTimerIfNeeded()
        return t
    }

    /// 루프를 바꾼다. seamless 가 true 면 이미 넣어 둔 소리가 새 루프와 어긋나지 않을 때만 바꾸고 true,
    /// 어긋나면(루프 끝이 이미 넣어 둔 곳보다 앞) 그대로 두고 false. 루프 길이만 바꿀 때는 늘 바꾼다.
    @discardableResult
    func setLoop(_ newLoop: Loop?, seamless: Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if seamless, let newLoop, loop == nil {
            if finished || writeFrame > newLoop.end { return false }
        }
        loop = newLoop
        return true
    }

    /// 지금까지 재생기에 넣어 둔 곳(곡 위치, 프레임)
    var writtenFrame: Int64 {
        lock.lock(); defer { lock.unlock() }
        return writeFrame
    }

    /// 흘려보낸 양 L 에 나가는 곡 위치(프레임)
    func frame(forL l: Double) -> Double {
        lock.lock(); defer { lock.unlock() }
        guard let last = pieces.last else { return Double(writeFrame) }
        if l >= Double(last.l) {
            return Double(last.frame) + min(l - Double(last.l), Double(last.count))
        }
        for p in pieces.reversed() where Double(p.l) <= l {
            return Double(p.frame) + min(l - Double(p.l), Double(p.count))
        }
        return Double(pieces[0].frame)
    }

    // MARK: 내부

    private struct Planned { let frame: Int64; let count: Int64; let isLast: Bool }

    /// 재생기에 넣을 다음 조각들을 정하고 기록한다(상태 잠금 안에서). 실제로 넣는 것은 send 가 잠금 밖에서 한다.
    private func planLocked(playedL: Int64) -> [Planned] {
        guard file != nil, active else { return [] }
        let ahead = Int64(PlaybackFeeder.horizon * sampleRate)
        var plan: [Planned] = []
        while writeL < playedL + ahead && !finished {
            var f = writeFrame
            if let lp = loop, lp.end > lp.start, f >= lp.end {
                f = lp.start + (f - lp.start) % (lp.end - lp.start)
            }
            guard f < length else { finished = true; break }
            var end = min(f + PlaybackFeeder.chunk, length)
            if let lp = loop, f < lp.end { end = min(end, lp.end) }
            let count = end - f
            let isLast = end >= length && loop == nil
            pieces.append(Piece(l: writeL, frame: f, count: count))
            writeL += count
            writeFrame = end
            if isLast { finished = true }
            plan.append(Planned(frame: f, count: count, isLast: isLast))
        }
        if pieces.count > 256 { pieces.removeFirst(pieces.count - 256) }
        return plan
    }

    private func send(_ plan: [Planned], file: AVAudioFile, token t: Int) {
        for p in plan {
            if p.isLast {
                player.scheduleSegment(file, startingFrame: p.frame, frameCount: AVAudioFrameCount(p.count), at: nil,
                                       completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    self?.lastPiecePlayed(token: t)
                }
            } else {
                player.scheduleSegment(file, startingFrame: p.frame, frameCount: AVAudioFrameCount(p.count),
                                       at: nil, completionHandler: nil)
            }
        }
    }

    private func lastPiecePlayed(token t: Int) {
        lock.lock()
        let current = t == token
        lock.unlock()
        if current { onFinished?(t) }
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let tm = DispatchSource.makeTimerSource(queue: queue)
        tm.schedule(deadline: .now() + .milliseconds(10), repeating: .milliseconds(10), leeway: .milliseconds(2))
        tm.setEventHandler { [weak self] in self?.tick() }
        timer = tm
        tm.resume()
    }

    /// 재생기가 내보낸 양을 보고 horizon 앞까지 채운다
    private func tick() {
        scheduleLock.lock(); defer { scheduleLock.unlock() }
        lock.lock()
        let isActive = active && !finished
        let t = token
        lock.unlock()
        guard isActive else { return }
        var played: Int64 = 0
        if let nodeTime = player.lastRenderTime, let pt = player.playerTime(forNodeTime: nodeTime) {
            played = max(0, pt.sampleTime)
        }
        lock.lock()
        guard t == token else { lock.unlock(); return }
        let plan = planLocked(playedL: played)
        let f = file
        lock.unlock()
        if let f, !plan.isEmpty { send(plan, file: f, token: t) }
    }
}
