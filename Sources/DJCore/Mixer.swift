import Foundation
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

    public init() {
        self.deckA = Deck(name: "A")
        self.deckB = Deck(name: "B")
        apply()
    }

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
