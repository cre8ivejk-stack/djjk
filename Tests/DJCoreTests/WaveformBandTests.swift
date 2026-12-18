import AVFoundation
import Foundation
import Testing
@testable import DJCore

/// 한 가지 높이(hz)의 소리만 2초 든 시험 파일
private func makeToneFile(hz: Double) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("djjk-band-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("tone-\(Int(hz)).wav")
    let sr = 44_100.0
    let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let frames = AVAudioFrameCount(sr * 2)
    let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buf.frameLength = frames
    for c in 0..<2 {
        let ch = buf.floatChannelData![c]
        for i in 0..<Int(frames) { ch[i] = 0.5 * Float(sin(2 * .pi * hz * Double(i) / sr)) }
    }
    try file.write(from: buf)
    return url
}

@Test func waveformSplitsLowAndHighSounds() throws {
    let low = try Waveform.analyze(url: makeToneFile(hz: 60))
    #expect(low.hasBands)
    let lb = try #require(low.bands(from: 0.5, to: 1.5))
    #expect(lb.low > 0.6)                 // 60Hz 는 거의 저음
    #expect(lb.low > lb.mid * 2)
    #expect(lb.low > lb.high * 5)

    let high = try Waveform.analyze(url: makeToneFile(hz: 8000))
    let hb = try #require(high.bands(from: 0.5, to: 1.5))
    #expect(hb.high > 0.5)                // 8kHz 는 거의 고음
    #expect(hb.high > hb.low * 10)

    #expect(low.bands(from: 10, to: 11) == nil)   // 곡 밖
    // 갈래 정보 없이 만든 파형은 bands 가 nil (예전 방식 그대로 그림)
    #expect(Waveform(peaks: [0.5, 1], peaksPerSecond: 100).bands(from: 0, to: 0.01) == nil)
}
