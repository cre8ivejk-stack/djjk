import Foundation
import Testing
@testable import DJCore

/// 덱 위 잠깐 알림: 싱크가 말없이 꺼지거나 템포가 잘리거나 큐가 바뀔 때 알려 주는지
@MainActor
struct DeckNoticeTests {
    @Test func manualTempoTurnsSyncOffWithNotice() throws {
        let mixer = Mixer()
        mixer.deckA.isSyncOn = true
        mixer.setTempo(mixer.deckA, percent: 2)
        #expect(mixer.deckA.isSyncOn == false)
        #expect(mixer.deckA.notice?.text.contains("싱크가 꺼졌어요") == true)

        // 싱크가 꺼져 있으면 템포를 움직여도 알림이 새로 뜨지 않는다
        let id = mixer.deckA.notice?.id
        mixer.setTempo(mixer.deckA, percent: 3)
        #expect(mixer.deckA.notice?.id == id)
    }

    @Test func narrowingTempoRangeAnnouncesClip() throws {
        let mixer = Mixer()
        let deck = mixer.deckB
        deck.tempoRange = 16
        mixer.setTempo(deck, percent: 12)
        #expect(deck.notice == nil)
        deck.tempoRange = 8
        #expect(deck.tempoPercent == 8)
        #expect(deck.notice?.text.contains("+12.00% → +8.00%") == true)
    }

    @Test func cueAndLoopLengthAnnounce() throws {
        let deck = Mixer().deckA
        deck.load(url: try makeBeatFile(bpm: 120, firstBeat: 0.2, seconds: 12))
        deck.seek(to: 4.2)
        deck.cue()
        #expect(deck.notice?.text.contains("큐 자리를") == true)

        deck.doubleLoop()     // 루프가 꺼져 있으면 다음 길이만 바뀐다
        #expect(deck.loopBeats == 8)
        #expect(deck.notice?.text == "루프를 켜면 8박으로 걸려요")
    }
}
