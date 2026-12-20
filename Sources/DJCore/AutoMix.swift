import Foundation
import Observation

/// 자동 믹스(C안): 대기열의 곡을 차례로 쉬는 덱에 미리 올려 두고,
/// 지금 곡의 소리가 끝나기 정한 박 수만큼 앞(또는 곡마다 찍어 둔 "나갈 곳")에서 싱크로 템포·박을 맞춰 다음 곡을 틀고,
/// 그 박 수 동안 크로스페이더를 옮기며 고른 방식대로 EQ 를 바꿔 넘긴다.
/// 두 곡의 BPM 이 다르면(16% 안쪽) 넘기기 전 32박 동안 지금 곡 템포를 다음 곡 원래 템포로 천천히 옮겨(템포 다리),
/// 다음 곡은 제 빠르기 그대로 박을 맞춰 들어온다. 차이가 더 크면 마디 끝에서 짧게(2박) 바꿔 넣고,
/// BPM 을 모르면 박 맞추기 없이 약 6초 동안 볼륨만 넘긴다.
/// 더해서: 대기열을 BPM 가까운 순서로 정렬, 넘기는 방식·끝 무음 기준 고르기, 곡마다 믹스 들어올 곳·나갈 곳 저장.
@MainActor
@Observable
public final class AutoMix {
    /// 대기열 한 곡
    public struct Item: Identifiable, Equatable, Sendable {
        public let id = UUID()
        public let url: URL
        public let title: String
        public let artist: String
        public init(url: URL, title: String, artist: String) {
            self.url = url
            self.title = title
            self.artist = artist
        }
    }

    public enum Phase: Equatable {
        case off
        /// 지금 곡을 틀고 넘길 때를 기다림
        case playing
        /// 넘기는 중(0…1)
        case mixing(progress: Double)
    }

    /// 넘기는 방식
    public enum Style: String, CaseIterable, Identifiable, Sendable {
        /// 크로스페이더만 옮김
        case crossfaderOnly = "크로스페이더만"
        /// 들어오는 곡 저음을 끈 채 시작해 절반에서 두 곡 저음을 바꿔 끼움
        case bassSwap = "저음 바꿔 끼기"
        /// 앞 절반 동안 나가는 곡 고음을 천천히 걷고, 절반에서 저음을 바꿔 끼움
        case highsFirst = "고음 먼저 걷기"
        public var id: String { rawValue }
        public var help: String {
            switch self {
            case .crossfaderOnly: return "고음·중음·저음 손잡이는 건드리지 않고 크로스페이더만 옮겨요"
            case .bassSwap: return "들어오는 곡은 저음을 끈 채 시작하고, 절반에서 두 곡의 저음을 맞바꿔요. 저음이 겹쳐 웅웅거리지 않아요"
            case .highsFirst: return "앞 절반 동안 나가는 곡의 고음을 천천히 걷어 내고, 절반에서 저음을 맞바꿔요"
            }
        }
    }

    /// 곡 끝 무음으로 보는 기준
    public enum Silence: String, CaseIterable, Identifiable, Sendable {
        case low = "아주 조용할 때만", normal = "보통", high = "작은 소리도 끝으로"
        public var id: String { rawValue }
        /// 가장 큰 소리를 1로 둔 크기
        public var level: Float {
            switch self {
            case .low: return 0.01
            case .normal: return 0.03
            case .high: return 0.08
            }
        }
    }

    public private(set) var queue: [Item] = []
    public private(set) var phase: Phase = .off
    public var isOn: Bool { phase != .off }
    /// 화면에 보일 한 줄 안내
    public private(set) var status = "꺼져 있어요"
    /// 넘기는 길이(박). 박을 맞출 때만 쓴다
    public var transitionBeats: Double = 16
    public static let transitionChoices: [Double] = [8, 16, 32]
    public var style: Style = .bassSwap
    public var silence: Silence = .normal
    /// 지금 틀고 있는 덱
    public private(set) weak var currentDeck: Deck?
    /// 지금 넘기는 동안 박을 맞췄는지
    public private(set) var isBeatMatched = false
    /// 믹스 지점을 바꾸면 화면이 다시 그리도록 올리는 숫자
    public private(set) var pointsVersion = 0

    /// 박을 맞춰 넘기는 템포 차이(%)의 한도. 이보다 크면 마디 끝에서 짧게 바꿔 넣는다
    public static let maxSyncPercent = 16.0
    /// 템포 다리: 넘기기 이만큼(박) 앞부터 나가는 곡 템포를 다음 곡 쪽으로 천천히 옮긴다
    public static let bridgeBeats = 32.0
    /// 짧게 바꿔 넣기: 나가는 곡이 사라지는 길이(박)
    public static let cutBeats = 2.0
    /// BPM 을 몰라 볼륨으로만 넘길 때의 길이(초, 곡 시간)
    public static let plainFadeSeconds = 6.0

    @ObservationIgnored private let mixer: Mixer
    @ObservationIgnored private let knownGrid: (URL) -> BeatGrid?
    @ObservationIgnored private let memory: TrackMemory?
    @ObservationIgnored private var timer: Timer?
    /// 넘기는 중의 기록
    @ObservationIgnored private var mix: MixState?
    /// 템포 다리 진행 기록(넘기기 전 나가는 곡 템포를 옮기는 중)
    @ObservationIgnored private var bridge: BridgeState?

    private struct BridgeState {
        let deck: Deck
        let startPos: Double          // 옮기기 시작한 곳(곡 시간)
        let startPercent: Double
        var lastSet: Double
        /// 사용자가 템포를 직접 움직이면 이번 넘기기에서는 더 옮기지 않는다
        var cancelled = false
    }

    private struct MixState {
        let from: Deck
        let to: Deck
        let fromSide: Float
        let startCrossfader: Float
        let beginPos: Double          // 나가는 곡의 넘기기 시작 위치(곡 시간)
        let length: Double            // 넘기는 길이(나가는 곡 시간)
        let style: Style
        let kind: Plan.Kind
        let fromLow: Float
        let toLow: Float
        let fromHigh: Float
        var swapped = false
        var lastProgress = 0.0
        var lastSetCrossfader: Float
    }

    /// knownGrid: 곡 목록이 이미 아는 BPM(없으면 덱이 분석). memory: 곡마다 믹스 지점을 저장할 곳
    public init(mixer: Mixer, memory: TrackMemory? = nil, knownGrid: @escaping (URL) -> BeatGrid? = { _ in nil }) {
        self.mixer = mixer
        self.memory = memory
        self.knownGrid = knownGrid
    }

    // MARK: 대기열

    /// 대기열 끝에 담는다. 이미 대기열에 있는 곡과 지금 틀고 있는 곡은 다시 담지 않는다(같은 파일이면 같은 곡).
    /// 담은 곡 수를 돌려준다.
    @discardableResult
    public func add(_ items: [Item]) -> Int {
        var seen = Set(queue.map { $0.url.standardizedFileURL })
        if isOn, let u = currentDeck?.fileURL?.standardizedFileURL { seen.insert(u) }
        let fresh = items.filter { seen.insert($0.url.standardizedFileURL).inserted }
        guard !fresh.isEmpty else { return 0 }
        queue.append(contentsOf: fresh)
        if isOn { prepareNext() }
        return fresh.count
    }

    public func remove(_ id: Item.ID) {
        guard let i = queue.firstIndex(where: { $0.id == id }) else { return }
        queue.remove(at: i)
        if isOn { prepareNext() }
    }

    /// 대기열 안에서 한 칸 위(-1)·아래(+1)로
    public func move(_ id: Item.ID, by step: Int) {
        guard let i = queue.firstIndex(where: { $0.id == id }) else { return }
        let j = i + step
        guard queue.indices.contains(j) else { return }
        queue.swapAt(i, j)
        if isOn { prepareNext() }
    }

    public func clear() {
        queue.removeAll()
    }

    /// 이 곡의 BPM(곡 목록이 알거나 저장된 값)
    public func bpm(of url: URL) -> Double? {
        knownGrid(url)?.bpm ?? memory?.saved(for: url)?.beatGrid?.bpm
    }

    /// 대기열을 BPM 이 가까운 곡끼리 이어지게 정렬한다. 지금 트는 곡(없으면 맨 앞 곡)에서 시작해
    /// 매번 템포 차이(반·두 배 템포는 맞춰서 봄)가 가장 작은 곡을 다음으로 고른다. BPM 을 모르는 곡은 뒤로.
    public func sortByBPM() {
        queue = AutoMix.sortedByBPM(queue, startBPM: currentDeck?.currentBPM, bpm: { self.bpm(of: $0.url) })
        if isOn { prepareNext() }
    }

    public static func sortedByBPM<T>(_ items: [T], startBPM: Double?, bpm: (T) -> Double?) -> [T] {
        var known = items.compactMap { item in bpm(item).map { (item, $0) } }
        let unknown = items.filter { bpm($0) == nil }
        var result: [T] = []
        var ref = startBPM
        while !known.isEmpty {
            let i: Int
            if let r = ref {
                i = known.indices.min { tempoGap(known[$0].1, r) < tempoGap(known[$1].1, r) }!
            } else {
                i = 0
            }
            let (item, b) = known.remove(at: i)
            result.append(item)
            ref = b
        }
        return result + unknown
    }

    /// 두 템포의 차이(%). 반·두 배 템포면 가까운 쪽으로 본다
    static func tempoGap(_ a: Double, _ b: Double) -> Double {
        abs(Mixer.syncTempoPercent(followerBPM: a, leaderCurrentBPM: b) ?? .infinity)
    }

    /// 다음에 넘어갈 덱(지금 덱의 반대쪽)
    public var nextDeck: Deck? { currentDeck.map { mixer.other($0) } }

    // MARK: 곡마다 믹스 지점

    /// 이 곡이 들어올 때 시작할 곳
    public func mixIn(for url: URL) -> Double? { memory?.saved(for: url)?.mixIn }
    /// 이 곡에서 넘기기 시작할 곳
    public func mixOut(for url: URL) -> Double? { memory?.saved(for: url)?.mixOut }

    /// 덱의 지금 위치(가까운 박에 맞춤)를 그 곡의 "들어올 곳"으로 저장
    public func setMixIn(_ deck: Deck) {
        guard let url = deck.fileURL, deck.isLoaded else { return }
        let t = deck.snapToBeat(deck.currentTime)
        memory?.update(url) { $0.mixIn = t }
        pointsVersion += 1
    }

    /// 덱의 지금 위치(가까운 박에 맞춤)를 그 곡의 "나갈 곳"으로 저장
    public func setMixOut(_ deck: Deck) {
        guard let url = deck.fileURL, deck.isLoaded else { return }
        let t = deck.snapToBeat(deck.currentTime)
        memory?.update(url) { $0.mixOut = t }
        pointsVersion += 1
    }

    public func clearMixPoints(_ deck: Deck) {
        guard let url = deck.fileURL else { return }
        memory?.update(url) { $0.mixIn = nil; $0.mixOut = nil }
        pointsVersion += 1
    }

    /// 믹스 지점을 저장할 수 있는지(곡 정보 저장소가 있을 때만)
    public var canSavePoints: Bool { memory != nil }

    // MARK: 켜기·끄기

    public func start() {
        guard !isOn else { return }
        let a = mixer.deckA, b = mixer.deckB
        let current: Deck
        if a.isPlaying || b.isPlaying {
            // 둘 다 재생 중이면 크로스페이더가 기운 쪽을 지금 곡으로 본다
            if a.isPlaying && b.isPlaying {
                current = mixer.crossfader <= 0 ? a : b
                mixer.other(current).pause()
            } else {
                current = a.isPlaying ? a : b
            }
        } else {
            guard let first = queue.first else {
                status = "대기열에 곡을 먼저 담아 주세요"
                return
            }
            queue.removeFirst()
            current = a
            load(first, into: a)
            guard a.isLoaded else {
                status = "첫 곡을 열 수 없어요: \(first.title)"
                return
            }
            a.isSyncOn = false
            if let p = mixIn(for: first.url), p < a.duration { a.seek(to: p) }
            a.play()
        }
        currentDeck = current
        mixer.other(current).isSyncOn = false
        mixer.crossfader = side(of: current)
        phase = .playing
        prepareNext()
        startTimer()
    }

    /// 끄기. 넘기는 중이면 거기서 멈추고 바꿨던 EQ 는 되돌린다(크로스페이더는 그 자리에 둔다).
    public func stop(message: String = "꺼져 있어요") {
        if let m = mix {
            restoreEQ(m)
            m.to.isSyncOn = false     // 들어오던 덱이 싱크 켠 채 남지 않게
            mix = nil
        }
        bridge = nil
        preparedURL = nil
        timer?.invalidate()
        timer = nil
        phase = .off
        isBeatMatched = false
        status = message
    }

    private func restoreEQ(_ m: MixState) {
        m.from.eqLow = m.fromLow
        m.from.eqHigh = m.fromHigh
        m.to.eqLow = m.toLow
    }

    // MARK: 진행

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 다음 곡을 쉬는 덱에 미리 올린다(이미 올라가 있으면 그대로)
    private func prepareNext() {
        guard phase == .playing, let current = currentDeck else { return }
        let next = mixer.other(current)
        guard !next.isPlaying else {
            status = "덱 \(next.name)이 재생 중이라 다음 곡을 올리지 못했어요"
            return
        }
        var skipped: [String] = []
        while let item = queue.first {
            if next.fileURL?.standardizedFileURL != item.url.standardizedFileURL {
                load(item, into: next)
                next.isSyncOn = false
                mixer.setTempo(next, percent: 0)
            }
            if next.isLoaded && next.fileURL?.standardizedFileURL == item.url.standardizedFileURL {
                preparedURL = next.fileURL?.standardizedFileURL
                status = (skipped.isEmpty ? "" : "열 수 없는 곡을 건너뛰었어요(\(skipped.joined(separator: ", "))). ")
                    + "다음 곡을 덱 \(next.name)에 올려 두었어요: \(item.title)"
                return
            }
            // 열 수 없는 곡(지워졌거나 망가진 파일)은 대기열에서 빼고 다음 곡으로
            skipped.append(item.title)
            queue.removeFirst()
        }
        preparedURL = next.fileURL?.standardizedFileURL
        status = (skipped.isEmpty ? "" : "열 수 없는 곡을 건너뛰었어요(\(skipped.joined(separator: ", "))). ")
            + "지금 곡이 마지막이에요. 대기열에 곡을 더 담으면 이어서 넘겨요"
    }

    /// 자동 믹스가 쉬는 덱에 올려 둔 곡(사용자가 손으로 다른 곡을 올렸는지 알아보려고)
    @ObservationIgnored private var preparedURL: URL?

    private func load(_ item: Item, into deck: Deck) {
        deck.load(url: item.url, title: item.title, artist: item.artist, knownBeatGrid: knownGrid(item.url))
    }

    func tick() {
        switch phase {
        case .off: return
        case .playing: waitForMixPoint()
        case .mixing: advanceMix()
        }
    }

    private func currentPlan(from: Deck, to: Deck) -> Plan {
        AutoMix.plan(from: from, to: to, beats: transitionBeats, silenceLevel: silence.level,
                     mixOut: from.fileURL.flatMap { mixOut(for: $0) })
    }

    private func waitForMixPoint() {
        guard let from = currentDeck else { stop(); return }
        let to = mixer.other(from)
        if !from.isPlaying {
            // 사용자가 멈췄거나 곡이 끝남
            if from.isLoaded && from.currentTime >= from.duration - 0.05, queue.isEmpty {
                stop(message: "대기열의 곡을 다 틀었어요")
            } else if from.isLoaded && from.currentTime < from.duration - 0.05 {
                status = "덱 \(from.name)이 멈춰 있어요. 다시 틀면 이어서 자동으로 넘겨요"
                return
            } else if let item = queue.first {
                // 넘기기 전에 곡이 끝남(아주 짧은 곡 등) → 다음 곡을 바로 시작(올라가 있을 때만)
                if to.isLoaded && to.fileURL?.standardizedFileURL == item.url.standardizedFileURL {
                    beginMix(from: from, to: to, at: from.currentTime)
                } else {
                    prepareNext()
                    if queue.isEmpty { stop(message: "대기열의 곡을 다 틀었어요") }
                }
            } else {
                stop(message: "대기열의 곡을 다 틀었어요")
            }
            return
        }
        guard let item = queue.first else { return }
        if to.isPlaying { return }
        if to.fileURL?.standardizedFileURL != item.url.standardizedFileURL {
            // 자동 믹스가 올린 곡이 아닌 다른 곡이 있으면 사용자가 손으로 올린 것 → 덮어쓰지 않고 멈춘다
            if let u = to.fileURL?.standardizedFileURL, let p = preparedURL, u != p {
                stop(message: "덱 \(to.name)에 곡을 직접 올려서 자동 믹스를 멈췄어요")
                return
            }
            prepareNext(); return
        }
        guard to.isLoaded else { return }
        let plan = currentPlan(from: from, to: to)
        // 박을 맞출 때는 내려박 0.1초 남짓 전에 시작 준비(싱크가 0.06초 뒤 시각에 맞춰 튼다).
        // 짧게 바꿔 넣을 때는 재생이 0.06초 뒤 시작하므로 그만큼 앞에서.
        let lead = (plan.kind == .cut ? Mixer.alignLead : 0.1) * from.playbackRate
        if from.currentTime >= plan.mixStart - lead {
            beginMix(from: from, to: to, at: plan.mixStart)
        } else {
            advanceBridge(from: from, plan: plan)
        }
    }

    /// 템포 다리: 넘기기 전 bridgeBeats 동안 나가는 곡 템포를 다음 곡 템포 쪽으로 곧게 옮긴다.
    /// 넘기기 시작할 때 두 곡 템포가 같아져서, 들어오는 곡은 제 빠르기(0%) 그대로 박을 맞춰 들어온다.
    private func advanceBridge(from: Deck, plan: Plan) {
        if let b = bridge, b.deck !== from { bridge = nil }
        guard plan.kind == .beatMatch, let target = plan.bridgeTargetPercent, let bStart = plan.bridgeStart,
              from.currentTime >= bStart else { return }
        if var b = bridge {
            if b.cancelled { return }
            if abs(from.tempoPercent - b.lastSet) > 0.05 {
                // 사용자가 템포를 직접 움직였다 → 이번에는 더 옮기지 않는다
                b.cancelled = true
                bridge = b
                return
            }
        } else {
            guard abs(target - from.tempoPercent) > 0.05 else { return }
            bridge = BridgeState(deck: from, startPos: from.currentTime, startPercent: from.tempoPercent,
                                 lastSet: from.tempoPercent)
            if let tb = mixer.other(from).bpm {
                status = String(format: "다음 곡 빠르기(%.1f BPM)로 천천히 맞추는 중", tb)
            }
        }
        guard var b = bridge else { return }
        let span = plan.mixStart - b.startPos
        let p = span > 0.01 ? min(max((from.currentTime - b.startPos) / span, 0), 1) : 1
        let pct = AutoMix.bridgeTempo(progress: p, from: b.startPercent, to: target)
        setTempoWidening(from, pct)
        b.lastSet = from.tempoPercent
        bridge = b
    }

    /// 템포 밀대 범위를 넘으면 범위를 넓힌 뒤 템포를 정한다
    private func setTempoWidening(_ deck: Deck, _ pct: Double) {
        if abs(pct) > deck.tempoRange, let wider = Deck.tempoRanges.first(where: { $0 >= abs(pct) }) {
            deck.tempoRange = wider
        }
        mixer.setTempo(deck, percent: pct)
    }

    private func beginMix(from: Deck, to: Deck, at mixStart: Double) {
        guard !queue.isEmpty else { return }
        let item = queue.removeFirst()
        let plan = currentPlan(from: from, to: to)
        let style = self.style
        let fromLow = from.eqLow, toLow = to.eqLow, fromHigh = from.eqHigh
        let synced = plan.synced && from.isPlaying
        let kind: Plan.Kind = synced ? .beatMatch : (plan.kind == .cut && from.isPlaying ? .cut : .fade)
        // 템포 다리를 건넜으면 나가는 곡 템포를 목표에 딱 맞춘다(사용자가 직접 움직였으면 그대로)
        if synced, let target = plan.bridgeTargetPercent, bridge?.cancelled != true,
           abs(target - from.tempoPercent) > 0.001 {
            setTempoWidening(from, target)
        }
        bridge = nil
        // 들어오는 곡은 시작점에 세우고(저음 바꿔 끼기면 저음을 끈 채) 시작
        to.releaseLoop()     // 걸린 루프만 풀고 그 곡에 저장된 루프는 남긴다
        to.seek(to: AutoMix.entryPoint(of: to, beatMatched: kind != .fade, mixIn: to.fileURL.flatMap { mixIn(for: $0) }))
        if style != .crossfaderOnly && kind == .beatMatch { to.eqLow = Deck.eqRange.lowerBound }
        if kind == .cut { from.eqLow = Deck.eqRange.lowerBound }   // 바꿔 넣는 순간 나가는 곡 저음을 뺀다
        if synced {
            to.isSyncOn = false
            mixer.toggleSync(to)          // 템포를 맞추고(못 맞추면 그냥 꺼진 채)
            mixer.togglePlay(to)          // 싱크가 켜졌으면 박을 맞춰 시작
        } else {
            to.isSyncOn = false
            to.play()
        }
        isBeatMatched = synced && to.isSyncOn
        let beginPos = max(mixStart, min(from.currentTime, from.duration))
        let remaining = max(0.5, plan.soundEnd - beginPos)
        let length = from.isPlaying ? min(plan.length, max(remaining, 1)) : 0
        mix = MixState(from: from, to: to, fromSide: side(of: from), startCrossfader: mixer.crossfader,
                       beginPos: beginPos, length: length, style: style, kind: kind,
                       fromLow: fromLow, toLow: toLow, fromHigh: fromHigh,
                       lastSetCrossfader: mixer.crossfader)
        phase = .mixing(progress: 0)
        let how = isBeatMatched ? "박을 맞춰 넘기는 중" : (kind == .cut ? "마디 끝에서 바꿔 넣는 중" : "볼륨으로 넘기는 중")
        status = how + ": \(item.title)"
        advanceMix()
    }

    private func advanceMix() {
        guard var m = mix else { phase = .playing; return }
        // 사용자가 크로스페이더를 직접 움직이면 자동 믹스를 멈춘다
        if abs(mixer.crossfader - m.lastSetCrossfader) > 0.02 {
            stop(message: "크로스페이더를 직접 움직여서 자동 믹스를 멈췄어요")
            return
        }
        if !m.to.isPlaying {
            stop(message: "들어오던 곡이 멈춰서 자동 믹스를 멈췄어요")
            return
        }
        var p: Double
        if !m.from.isPlaying || m.length <= 0 {
            p = 1
        } else {
            p = (m.from.currentTime - m.beginPos) / m.length
        }
        p = min(max(p, m.lastProgress), 1)      // 루프 등으로 위치가 뒤로 가도 거꾸로 가지 않게
        m.lastProgress = p

        let x = m.kind == .cut
            ? AutoMix.cutCrossfader(progress: p, toSide: -m.fromSide)
            : AutoMix.crossfader(progress: p, from: m.startCrossfader, toSide: -m.fromSide)
        mixer.crossfader = x
        m.lastSetCrossfader = mixer.crossfader
        // 고음 먼저 걷기: 앞 절반 동안 나가는 곡 고음을 원래 값에서 꺼짐까지 곧게 내린다
        if m.kind == .beatMatch && m.style == .highsFirst && !m.swapped {
            m.from.eqHigh = AutoMix.highsFirstLevel(progress: p, from: m.fromHigh)
        }
        // 저음 바꿔 끼기: 절반에서 들어오는 곡 저음을 살리고 나가는 곡 저음을 끈다
        if m.kind == .beatMatch && m.style != .crossfaderOnly && p >= 0.5 && !m.swapped {
            m.to.eqLow = m.toLow
            m.from.eqLow = Deck.eqRange.lowerBound
            m.swapped = true
        }
        mix = m
        phase = .mixing(progress: p)
        if p >= 1 { finishMix(m) }
    }

    private func finishMix(_ m: MixState) {
        mix = nil
        m.from.pause()
        m.from.eqLow = m.fromLow
        m.from.eqHigh = m.fromHigh
        // 들어온 곡은 맞춘 템포를 그대로 두고 싱크만 먼저 끈다.
        // 나간 덱 템포를 0% 로 되돌릴 때 들어온 덱이 따라 움직이지 않게 반드시 이 순서로.
        m.to.isSyncOn = false
        m.from.isSyncOn = false
        mixer.setTempo(m.from, percent: 0)
        currentDeck = m.to
        isBeatMatched = false
        phase = .playing
        prepareNext()
    }

    private func side(of deck: Deck) -> Float { deck === mixer.deckA ? -1 : 1 }

    // MARK: 계산(시험용으로 공개)

    public struct Plan: Equatable {
        /// 넘기는 방식
        public enum Kind: Equatable, Sendable {
            /// 박을 맞춰 겹쳐 넘김(템포가 다르면 그 전에 템포 다리로 맞춤)
            case beatMatch
            /// 템포 차이가 커서 마디 끝에서 짧게 바꿔 넣음
            case cut
            /// BPM 을 몰라 볼륨으로만 넘김
            case fade
        }
        /// 나가는 곡에서 넘기기를 시작할 위치(곡 시간)
        public var mixStart: Double
        /// 넘기는 길이(나가는 곡 시간)
        public var length: Double
        /// 나가는 곡의 소리가 끝나는 곳
        public var soundEnd: Double
        public var kind: Kind
        /// 템포 다리를 시작할 곳(나가는 곡 시간). 옮길 템포가 없으면 nil
        public var bridgeStart: Double? = nil
        /// 템포 다리 끝에서 나가는 곡이 가질 템포(%) — 다음 곡의 원래 BPM 과 같아지는 값
        public var bridgeTargetPercent: Double? = nil
        /// 박을 맞춰 넘기는지
        public var synced: Bool { kind == .beatMatch }
    }

    /// 넘길 계획.
    /// - 템포 차이 maxSyncPercent 안쪽: 소리 끝에서 넘기는 길이만큼 앞의 마디(4박) 머리에서 박을 맞춰 넘긴다.
    ///   그 앞 bridgeBeats 박 동안 나가는 곡 템포를 다음 곡 원래 BPM 쪽으로 옮긴다(템포 다리).
    /// - 그보다 크면: 소리 끝 가까운 마디 머리에서 다음 곡을 바로 넣고 나가는 곡은 cutBeats 박 안에 뺀다.
    /// - BPM 을 모르면: plainFadeSeconds 동안 볼륨으로 넘긴다.
    /// 곡에 "나갈 곳"(mixOut)을 찍어 두었으면 거기서 시작하고, 길이는 소리 끝까지 남은 만큼으로 줄인다.
    public static func plan(from: Deck, to: Deck, beats: Double,
                            silenceLevel: Float = Silence.normal.level, mixOut: Double? = nil) -> Plan {
        let end = soundEnd(waveform: from.waveform, duration: from.duration, silenceLevel: silenceLevel)
        let out = mixOut.flatMap { $0 >= 0 && $0 < end - 1 ? $0 : nil }
        if let g = from.beatGrid, let fBPM = from.currentBPM, let tBPM = to.bpm, to.beatGrid != nil,
           let gap = Mixer.syncTempoPercent(followerBPM: tBPM, leaderCurrentBPM: fBPM) {
            if abs(gap) <= maxSyncPercent {
                let full = beats * g.beatLength
                var plan = out.map { Plan(mixStart: $0, length: min(full, end - $0), soundEnd: end, kind: .beatMatch) }
                    ?? Plan(mixStart: downbeat(atOrBefore: max(0, end - full), grid: g),
                            length: full, soundEnd: end, kind: .beatMatch)
                // 나가는 곡이 다음 곡 원래 BPM(반·두 배면 가까운 쪽)에 닿는 템포
                if let target = Mixer.syncTempoPercent(followerBPM: g.bpm, leaderCurrentBPM: tBPM) {
                    plan.bridgeTargetPercent = target
                    plan.bridgeStart = max(0, plan.mixStart - bridgeBeats * g.beatLength)
                }
                return plan
            }
            let cut = cutBeats * g.beatLength
            if let out {
                return Plan(mixStart: out, length: min(cut, end - out), soundEnd: end, kind: .cut)
            }
            let start = downbeat(atOrBefore: max(0, end - cut), grid: g)
            return Plan(mixStart: start, length: max(0.2, min(cut, end - start)), soundEnd: end, kind: .cut)
        }
        if let out {
            return Plan(mixStart: out, length: min(plainFadeSeconds, end - out), soundEnd: end, kind: .fade)
        }
        let length = min(plainFadeSeconds, max(1, end / 4))
        return Plan(mixStart: max(0, end - length), length: length, soundEnd: end, kind: .fade)
    }

    /// 템포 다리 진행에 따른 템포(%): 시작 값에서 목표까지 곧게
    public static func bridgeTempo(progress p: Double, from start: Double, to target: Double) -> Double {
        let q = min(max(p, 0), 1)
        return start + (target - start) * q
    }

    /// 짧게 바꿔 넣기의 크로스페이더: 시작하자마자 가운데(들어오는 곡 제 소리)로, 끝까지 들어오는 쪽 끝으로.
    /// 나가는 곡은 그동안 부드럽게(코사인 곡선) 사라진다.
    public static func cutCrossfader(progress p: Double, toSide: Float) -> Float {
        toSide * Float(min(max(p, 0), 1))
    }

    /// 들어오는 곡의 시작점: "들어올 곳"을 찍어 두었으면 거기, 아니면 큐, 아니면 첫 박(박을 맞출 때) 또는 소리가 처음 나는 곳
    public static func entryPoint(of deck: Deck, beatMatched: Bool, mixIn: Double? = nil) -> Double {
        if let p = mixIn, p >= 0, p < deck.duration - 1 { return p }
        if deck.cuePoint > 0.01 { return deck.cuePoint }
        if beatMatched, let g = deck.beatGrid { return max(0, g.firstBeat) }
        return soundStart(waveform: deck.waveform)
    }

    /// 마지막으로 소리가 나는 곳(그 뒤 무음은 건너뜀). 파형이 없으면 곡 끝
    public static func soundEnd(waveform: Waveform?, duration: Double,
                                silenceLevel: Float = Silence.normal.level) -> Double {
        guard let w = waveform, !w.peaks.isEmpty else { return duration }
        guard let i = w.peaks.lastIndex(where: { $0 > silenceLevel }) else { return duration }
        return min(duration, Double(i + 1) / w.peaksPerSecond)
    }

    /// 처음 소리가 나는 곳. 파형이 없으면 0
    public static func soundStart(waveform: Waveform?, silenceLevel: Float = Silence.normal.level) -> Double {
        guard let w = waveform, let i = w.peaks.firstIndex(where: { $0 > silenceLevel }) else { return 0 }
        return Double(i) / w.peaksPerSecond
    }

    /// t 와 같거나 앞에 있는 마디 머리(첫 박부터 4박마다)
    public static func downbeat(atOrBefore t: Double, grid g: BeatGrid) -> Double {
        let bar = 4 * g.beatLength
        let k = ((t - g.firstBeat) / bar).rounded(.down)
        return max(0, g.firstBeat + k * bar)
    }

    /// 넘기는 동안의 크로스페이더: 시작 값에서 들어오는 쪽 끝(toSide)까지 곧게 옮긴다.
    /// 곡선(가운데에서 둘 다 1)과 겹쳐서 앞 절반은 들어오는 곡이 커지고, 뒤 절반은 나가는 곡이 줄어든다.
    public static func crossfader(progress p: Double, from start: Float, toSide: Float) -> Float {
        let q = Float(min(max(p, 0), 1))
        return start + (toSide - start) * q
    }

    /// 고음 먼저 걷기: 진행 0 → 원래 값, 0.5 이상 → 꺼짐
    public static func highsFirstLevel(progress p: Double, from start: Float) -> Float {
        let q = Float(min(max(p / 0.5, 0), 1))
        return start + (Deck.eqRange.lowerBound - start) * q
    }
}
