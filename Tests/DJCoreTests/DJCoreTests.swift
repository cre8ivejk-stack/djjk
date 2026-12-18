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
    deck.play()
    #expect(deck.isPlaying)
    try await Task.sleep(nanoseconds: 500_000_000)
    deck.pause()
    #expect(!deck.isPlaying)
    #expect(deck.currentTime > 0.2 && deck.currentTime < 1.0)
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

@Test func timeFormatting() {
    #expect(formatTime(0) == "0:00")
    #expect(formatTime(185.7) == "3:05")
    #expect(formatTime(nil) == "-:--")
}
