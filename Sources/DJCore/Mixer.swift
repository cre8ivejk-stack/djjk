import AVFoundation
import Observation

/// 가운데 믹서: 덱 A·B 두 개와 크로스페이더.
/// 덱별 볼륨·EQ 는 각 Deck 에 있고, 여기서는 크로스페이더 몫을 두 덱에 나눠 준다.
@MainActor
@Observable
public final class Mixer {
    public let deckA: Deck
    public let deckB: Deck


    /// -1 = 덱 A만, 0 = 둘 다 크게, +1 = 덱 B만
    public var crossfader: Float = 0 { didSet { apply() } }

    /// 곡마다 소리 크기 자동 맞추기(두 덱 함께). 앱을 다시 켜도 기억한다
    public var autoGainOn: Bool {
        didSet {
            deckA.autoGainOn = autoGainOn
            deckB.autoGainOn = autoGainOn
            UserDefaults.standard.set(autoGainOn, forKey: Self.autoGainKey)
        }
    }
    /// 소리 깨짐 막기(마스터 리미터). 앱을 다시 켜도 기억한다
    public var limiterOn: Bool {
        didSet {
            AudioEngine.shared.setLimiter(on: limiterOn)
            UserDefaults.standard.set(limiterOn, forKey: Self.limiterKey)
        }
    }
    private static let autoGainKey = "autoGainOn", limiterKey = "limiterOn"

    /// 모든 소리가 모이는 곳의 크기 막대(리미터 앞). 1 을 넘으면 리미터가 눌러 준 것
    public var masterMeter: LevelMeter { AudioEngine.shared.masterMeter }

    /// memory 를 주면 두 덱이 곡별 BPM·큐·핫큐·루프를 저장하고 되살린다
    public init(memory: TrackMemory? = nil) {
        self.deckA = Deck(name: "A")
        self.deckB = Deck(name: "B")
        deckA.memory = memory
        deckB.memory = memory
        let d = UserDefaults.standard
        autoGainOn = d.object(forKey: Self.autoGainKey) as? Bool ?? true
        limiterOn = d.object(forKey: Self.limiterKey) as? Bool ?? true
        deckA.autoGainOn = autoGainOn
        deckB.autoGainOn = autoGainOn
        AudioEngine.shared.setLimiter(on: limiterOn)
        apply()
        deckA.onTempoInputsChanged = { [weak self] in self?.tempoInputsChanged(self?.deckA) }
        deckB.onTempoInputsChanged = { [weak self] in self?.tempoInputsChanged(self?.deckB) }
    }

    public func other(_ deck: Deck) -> Deck { deck === deckA ? deckB : deckA }

    // MARK: 템포·싱크

    /// 사용자가 템포 밀대를 움직였을 때. 직접 움직이면 그 덱의 싱크는 꺼진다.
    public func setTempo(_ deck: Deck, percent: Double) {
        if deck.isSyncOn {
            deck.isSyncOn = false
            deck.announce("템포를 직접 움직여서 싱크가 꺼졌어요")
        }
        deck.tempoPercent = min(max(percent, -deck.tempoRange), deck.tempoRange)
    }

    /// 싱크 단추. 켜면 이 덱이 다른 덱의 템포를 따라가고(다른 덱은 싱크가 꺼져 기준이 됨),
    /// 둘 다 재생 중이면 박 위치까지 맞춘다.
    public func toggleSync(_ deck: Deck) {
        if deck.isSyncOn {
            deck.isSyncOn = false
            return
        }
        let leader = other(deck)
        guard deck.beatGrid != nil, leader.beatGrid != nil else { return }
        leader.isSyncOn = false
        deck.isSyncOn = true
        matchTempo(deck, to: leader)
        if deck.isPlaying && leader.isPlaying { alignPhase(deck, to: leader) }
    }

    /// 재생/일시정지. 싱크가 켜진 덱을 재생하면 다른 덱(재생 중)과 박 위치를 맞춘 뒤 시작한다.
    public func togglePlay(_ deck: Deck) {
        if deck.isPlaying { deck.pause(); return }
        let leader = other(deck)
        if deck.isSyncOn, leader.isPlaying, alignPhase(deck, to: leader) { return }
        deck.play()
    }

    /// 핫큐 단추. 비어 있으면 지금 자리를 저장하고, 저장돼 있으면 그곳으로 뛴다
    /// (재생 중이면 계속 재생, 멈춰 있으면 그곳부터 재생 — 싱크가 켜져 있으면 다른 덱과 박을 맞춰 시작).
    public func hotCue(_ deck: Deck, _ index: Int) {
        guard deck.isLoaded, deck.hotCues.indices.contains(index) else { return }
        guard let t = deck.hotCues[index] else { deck.setHotCue(index); return }
        if deck.isPlaying {
            deck.jump(to: t)
        } else {
            deck.seek(to: t)
            togglePlay(deck)
        }
    }

    /// 따라갈 템포(%) 계산. 반·두 배 템포 곡이면(예: 87 ↔ 174) 가까운 쪽에 맞춘다. 못 맞추면 nil.
    public nonisolated static func syncTempoPercent(followerBPM: Double, leaderCurrentBPM: Double) -> Double? {
        guard followerBPM > 0, leaderCurrentBPM > 0 else { return nil }
        let candidates = [leaderCurrentBPM, leaderCurrentBPM * 2, leaderCurrentBPM / 2]
        let target = candidates.min { abs(log($0 / followerBPM)) < abs(log($1 / followerBPM)) }!
        return (target / followerBPM - 1) * 100
    }

    /// 따라가기 도중에 또 따라가기가 불리지 않게 막는 표시
    @ObservationIgnored private var isFollowing = false

    private func tempoInputsChanged(_ deck: Deck?) {
        guard let deck, !isFollowing else { return }
        isFollowing = true
        defer { isFollowing = false }
        let o = other(deck)
        if o.isSyncOn { matchTempo(o, to: deck) }       // 기준 덱이 바뀌면 따라가는 덱도
        if deck.isSyncOn { matchTempo(deck, to: o) }    // 따라가는 덱의 박자 정보가 바뀌면 다시 맞춤
    }

    private func matchTempo(_ follower: Deck, to leader: Deck) {
        guard let fBPM = follower.bpm, let lBPM = leader.currentBPM,
              let p = Mixer.syncTempoPercent(followerBPM: fBPM, leaderCurrentBPM: lBPM) else { return }
        // 밀대 범위를 넘으면 범위를 넓힌다
        if abs(p) > follower.tempoRange, let wider = Deck.tempoRanges.first(where: { $0 >= abs(p) }) {
            follower.tempoRange = wider
        }
        let limit = follower.tempoRange
        follower.tempoPercent = min(max(p, -limit), limit)
    }

    /// 조금 뒤(alignLead 초 뒤) 한 시각을 정해, 그때 따라가는 덱의 박이 기준 덱의 박과 같은 때 오도록
    /// 위치를 옮겨(반 박 안쪽으로 가장 가깝게) 정확히 그 시각에 재생을 시작한다.
    /// "지금 바로" 다시 틀면 소리 장치 차례를 기다리느라 수십 ms 늦게 들어가서 이렇게 한다. 맞췄으면 true.
    @discardableResult
    func alignPhase(_ follower: Deck, to leader: Deck) -> Bool {
        guard leader.isPlaying, let fg = follower.beatGrid, let lg = leader.beatGrid,
              let fCur = follower.currentBPM, let lCur = leader.currentBPM else { return false }
        // 템포가 두 배·반이면 박 비율을 맞춘다
        let ratio = (fCur / lCur).rounded() >= 2 ? 2.0 : ((lCur / fCur).rounded() >= 2 ? 0.5 : 1.0)
        let host = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: Mixer.alignLead)
        var target = lg.phase(at: leader.position(atHostTime: host)) * ratio
        target -= target.rounded(.down)
        let at = follower.position(atHostTime: host)
        var diff = target - fg.phase(at: at)
        diff -= diff.rounded()            // -0.5 … 0.5 박
        var to = at + diff * fg.beatLength
        if to < 0 { to += fg.beatLength }
        follower.play(from: to, atHostTime: host)
        return true
    }

    /// 박 맞춰 시작할 때 미리 잡는 여유(초). 소리 장치가 한 차례 처리하는 시간보다 길어야 한다.
    static let alignLead = 0.06

    /// 크로스페이더 위치에 따른 두 덱 몫.
    /// 가운데에서는 둘 다 1(제 소리 그대로), 한쪽 끝으로 갈수록 반대쪽이 부드럽게(코사인 곡선) 줄어 끝에서 0.
    public nonisolated static func gains(crossfader x: Float) -> (a: Float, b: Float) {
        let c = min(max(x, -1), 1)
        let a: Float = c <= 0 ? 1 : cos(c * .pi / 2)
        let b: Float = c >= 0 ? 1 : cos(-c * .pi / 2)
        return (a < 1e-6 ? 0 : a, b < 1e-6 ? 0 : b)
    }

    /// 곡 목록에서 두 번 눌렀을 때 올릴 덱: 덱 A가 재생 중이고 덱 B가 쉬고 있으면 B, 아니면 A.
    public var deckForQuickLoad: Deck {
        (deckA.isPlaying && !deckB.isPlaying) ? deckB : deckA
    }

    private func apply() {
        let g = Mixer.gains(crossfader: crossfader)
        deckA.crossfaderGain = g.a
        deckB.crossfaderGain = g.b
    }
}
