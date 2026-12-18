import AVFoundation
import Foundation
import Testing
@testable import DJCore

/// 시험용 소리 파일(1초 쉬고 2초 440Hz 소리)을 만든다.
private func makeTestFile() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("djjk-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("시험곡.wav")
    let sr = 44_100.0
    let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let frames = AVAudioFrameCount(sr * 3)
    let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buf.frameLength = frames
    for c in 0..<2 {
        let ch = buf.floatChannelData![c]
        for i in 0..<Int(frames) {
            ch[i] = i < Int(sr) ? 0 : 0.5 * Float(sin(2 * .pi * 440 * Double(i) / sr))
        }
    }
    try file.write(from: buf)
    return url
}

@Test func waveformFindsQuietAndLoudParts() throws {
    let url = try makeTestFile()
    let wf = try Waveform.analyze(url: url)
    #expect(abs(wf.duration - 3) < 0.05)
    #expect((wf.peak(from: 0, to: 0.9) ?? 1) < 0.01)      // 처음 1초는 조용
    #expect((wf.peak(from: 1.1, to: 2.9) ?? 0) > 0.9)     // 뒤 2초는 큼(1로 맞춤)
    #expect(wf.peak(from: 10, to: 11) == nil)             // 곡 밖
}

@Test @MainActor func deckLoadsSeeksAndStops() async throws {
    let url = try makeTestFile()
    let deck = Deck(name: "A")
    deck.load(url: url)
    #expect(deck.isLoaded)
    #expect(deck.title == "시험곡")
    #expect(abs(deck.duration - 3) < 0.01)
    deck.seek(to: 2)
    #expect(abs(deck.currentTime - 2) < 0.01)
    deck.seek(to: 99)
    #expect(abs(deck.currentTime - 3) < 0.01)
    deck.stop()
    #expect(deck.currentTime == 0)
    #expect(!deck.isPlaying)
    // 파형이 뒤에서 만들어진다
    for _ in 0..<100 where deck.waveform == nil { try await Task.sleep(nanoseconds: 20_000_000) }
    #expect(deck.waveform != nil)
}

/// 실제 소리 장치로 재생해 위치가 흘러가는지 본다 (앞 1초가 무음이라 소리는 안 난다).
@Test @MainActor func deckPlaysAndPauses() async throws {
    let url = try makeTestFile()
    let deck = Deck(name: "A")
    deck.load(url: url)
    let started = Date()
    deck.play()
    #expect(deck.isPlaying)
    try await Task.sleep(nanoseconds: 500_000_000)
    deck.pause()
    let elapsed = Date().timeIntervalSince(started)   // 여러 시험을 함께 돌리면 0.5초보다 길어질 수 있다
    #expect(!deck.isPlaying)
    // 재생은 누른 뒤 0.06초 뒤에 시작한다(여유 있게 0.3초까지 봐준다)
    #expect(deck.currentTime > elapsed - 0.3 && deck.currentTime <= elapsed - 0.05,
            "흐른 시간 \(elapsed), 위치 \(deck.currentTime)")
    let pausedAt = deck.currentTime
    try await Task.sleep(nanoseconds: 200_000_000)
    #expect(deck.currentTime == pausedAt)   // 멈춘 뒤에는 그대로
}

@Test @MainActor func deckRejectsNonAudio() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("not-audio-\(UUID().uuidString).mp3")
    try Data("hello".utf8).write(to: url)
    let deck = Deck(name: "A")
    deck.load(url: url)
    #expect(!deck.isLoaded)
    #expect(deck.errorMessage != nil)
}

@Test func libraryFindsAudioFilesAndReadsLength() async throws {
    let url = try makeTestFile()
    let dir = url.deletingLastPathComponent()
    try Data().write(to: dir.appendingPathComponent("메모.txt"))
    let found = Library.findAudioFiles(in: dir)
    #expect(found.map(\.lastPathComponent) == ["시험곡.wav"])
    let info = await Library.readInfo(url: url)
    #expect(abs((info.duration ?? 0) - 3) < 0.05)
}

@Test func crossfaderCurve() {
    let mid = Mixer.gains(crossfader: 0)
    #expect(mid.a == 1 && mid.b == 1)                   // 가운데는 둘 다 그대로
    let left = Mixer.gains(crossfader: -1)
    #expect(left.a == 1 && left.b == 0)                 // 왼쪽 끝은 A만
    let right = Mixer.gains(crossfader: 1)
    #expect(right.a == 0 && right.b == 1)               // 오른쪽 끝은 B만
    let half = Mixer.gains(crossfader: 0.5)
    #expect(half.b == 1 && abs(half.a - 0.7071) < 0.001)
    #expect(Mixer.gains(crossfader: 5).a == 0)          // 범위 밖은 끝으로
}

@Test @MainActor func mixerAppliesVolumeAndCrossfader() {
    let mixer = Mixer()
    #expect(mixer.deckA.outputGain == 1 && mixer.deckB.outputGain == 1)
    mixer.deckA.volume = 0.5
    #expect(abs(mixer.deckA.outputGain - 0.5) < 0.001)
    mixer.crossfader = 1
    #expect(mixer.deckA.outputGain == 0)
    #expect(mixer.deckB.outputGain == 1)
    mixer.crossfader = -1
    #expect(abs(mixer.deckA.outputGain - 0.5) < 0.001)
    #expect(mixer.deckB.outputGain == 0)
    mixer.deckA.eqLow = -26
    mixer.deckA.eqHigh = 3
    mixer.deckA.resetEQ()
    #expect(mixer.deckA.eqLow == 0 && mixer.deckA.eqHigh == 0)
}

/// 두 덱을 동시에 재생해 둘 다 위치가 흘러가는지 본다.
@Test @MainActor func twoDecksPlayTogether() async throws {
    let mixer = Mixer()
    mixer.deckA.volume = 0
    mixer.deckB.volume = 0
    mixer.deckA.load(url: try makeTestFile())
    mixer.deckB.load(url: try makeTestFile())
    #expect(mixer.deckForQuickLoad === mixer.deckA)
    mixer.deckA.play()
    #expect(mixer.deckForQuickLoad === mixer.deckB)     // A가 돌면 다음 곡은 B로
    mixer.deckB.play()
    try await Task.sleep(nanoseconds: 400_000_000)
    #expect(mixer.deckA.isPlaying && mixer.deckB.isPlaying)
    #expect(mixer.deckA.currentTime > 0.15)
    #expect(mixer.deckB.currentTime > 0.15)
    mixer.deckA.stop()
    mixer.deckB.stop()
}

/// 덱 A가 재생 중일 때 덱 B에 곡을 올려도 A가 끊기지 않는지 본다.
@Test @MainActor func loadingDeckBDoesNotStopDeckA() async throws {
    let mixer = Mixer()
    mixer.deckA.volume = 0
    mixer.deckB.volume = 0
    mixer.deckA.load(url: try makeTestFile())
    mixer.deckA.play()
    try await Task.sleep(nanoseconds: 200_000_000)
    mixer.deckB.load(url: try makeTestFile())
    mixer.deckB.play()
    let before = mixer.deckA.currentTime
    try await Task.sleep(nanoseconds: 300_000_000)
    #expect(mixer.deckA.isPlaying)
    #expect(mixer.deckA.currentTime > before + 0.15)    // A는 계속 흘러감
    #expect(mixer.deckB.currentTime > 0.1)
    mixer.deckA.stop()
    mixer.deckB.stop()
}

@Test func timeFormatting() {
    #expect(formatTime(0) == "0:00")
    #expect(formatTime(185.7) == "3:05")
    #expect(formatTime(nil) == "-:--")
}
