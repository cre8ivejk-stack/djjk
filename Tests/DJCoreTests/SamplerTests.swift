import AVFoundation
import Foundation
import Testing
@testable import DJCore

/// 효과음 샘플러 시험. 저장 파일은 시험마다 임시 폴더에 만든다.
@MainActor
struct SamplerTests {
    let dir: URL
    var fileURL: URL { dir.appendingPathComponent("sampler.json") }

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("djjk-sampler-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    @Test func everySynthSoundIsAudibleAndSafe() {
        for s in SynthSound.allCases {
            let x = s.samples()
            let seconds = Double(x.count) / SynthSound.sampleRate
            #expect(seconds > 0.5 && seconds < 5, "\(s.name) 길이 \(seconds)")
            let peak = x.reduce(0) { max($0, abs($1)) }
            #expect(peak > 0.7 && peak <= 0.8001, "\(s.name) 최고 크기 \(peak)")
            #expect(!x.contains { $0.isNaN })
            // 처음과 끝은 0 근처(딸깍 소리 없음)
            #expect(abs(x.first!) < 0.01 && abs(x.last!) < 0.01, "\(s.name) 처음·끝")
        }
    }

    @Test func eightPadsWithDifferentDefaults() {
        let s = Sampler(fileURL: nil, connectAudio: false)
        #expect(s.pads.count == 8)
        #expect(Set(s.pads.map(\.name)).count == 8)
        #expect(s.pads[0].name == "에어혼" && s.pads[1].name == "사이렌")
        #expect(s.pads.allSatisfy { $0.duration > 0.5 && !$0.isCustom })
    }

    @Test func customFileVolumeAndNameSurviveRestart() throws {
        // 한 채널 22.05kHz 1초짜리 소리 파일
        let wav = dir.appendingPathComponent("내 효과음.wav")
        try writeTone(to: wav, sampleRate: 22_050, channels: 1, seconds: 1)
        #expect(try AVAudioFile(forReading: wav).length == 22_050)

        let s1 = Sampler(fileURL: fileURL, connectAudio: false)
        try s1.assignFile(2, url: wav)
        s1.setVolume(2, 0.4)
        s1.rename(5, "  내 쿵  ")
        s1.setMasterVolume(0.5)
        #expect(s1.pads[2].name == "내 효과음")
        #expect(abs(s1.pads[2].duration - 1) < 0.01)     // 44.1kHz 로 바꿔도 길이 그대로

        let s2 = Sampler(fileURL: fileURL, connectAudio: false)
        #expect(s2.pads[2].isCustom && s2.pads[2].name == "내 효과음")
        #expect(abs(s2.pads[2].volume - 0.4) < 0.001)
        #expect(s2.pads[5].name == "내 쿵")
        #expect(abs(s2.masterVolume - 0.5) < 0.001)

        s2.resetToDefault(2)
        let s3 = Sampler(fileURL: fileURL, connectAudio: false)
        #expect(!s3.pads[2].isCustom && s3.pads[2].name == SynthSound.laser.name)
    }

    @Test func missingCustomFileFallsBackToDefault() throws {
        let wav = dir.appendingPathComponent("곧 지울 소리.wav")
        try writeTone(to: wav, sampleRate: 44_100, channels: 2, seconds: 0.5)
        let s1 = Sampler(fileURL: fileURL, connectAudio: false)
        try s1.assignFile(0, url: wav)
        try FileManager.default.removeItem(at: wav)

        let s2 = Sampler(fileURL: fileURL, connectAudio: false)
        #expect(s2.pads[0].problem != nil)
        #expect(s2.pads[0].duration > 1)                   // 기본 에어혼 길이
    }

    @Test func badFileIsRejectedAndPadKept() throws {
        let bad = dir.appendingPathComponent("소리아님.wav")
        try Data("소리 아님".utf8).write(to: bad)
        let s = Sampler(fileURL: nil, connectAudio: false)
        #expect(throws: (any Error).self) { try s.assignFile(1, url: bad) }
        #expect(!s.pads[1].isCustom && s.pads[1].name == "사이렌")
    }

    @Test func brokenSettingsFileIsKeptAside() throws {
        try Data("{ 망가진".utf8).write(to: fileURL)
        let s = Sampler(fileURL: fileURL, connectAudio: false)
        #expect(s.pads[0].name == "에어혼")
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names.contains { $0.hasPrefix("sampler-읽지못함-") })
    }

    /// 실제 소리 장치로: 누르면 재생 중이 되고, 끝나면 저절로 꺼지고, 다시 누르면 처음부터
    @Test func triggerPlaysAndFinishes() async throws {
        let s = Sampler(fileURL: nil, connectAudio: true)
        s.setMasterVolume(0.05)
        s.trigger(7)                                        // 경보음 약 1초
        #expect(s.pads[7].isPlaying)
        try await Task.sleep(for: .milliseconds(300))
        s.trigger(7)                                        // 다시 누름: 앞 재생의 끝 알림은 무시돼야 함
        try await Task.sleep(for: .milliseconds(300))
        #expect(s.pads[7].isPlaying)
        try await Task.sleep(for: .milliseconds(1500))
        #expect(!s.pads[7].isPlaying)

        s.trigger(1)
        s.stopAll()
        #expect(s.pads.allSatisfy { !$0.isPlaying })
    }

    private func writeTone(to url: URL, sampleRate: Double, channels: AVAudioChannelCount, seconds: Double) throws {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels)!
        let n = AVAudioFrameCount(seconds * sampleRate)
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n)!
        buf.frameLength = n
        for ch in 0..<Int(channels) {
            for i in 0..<Int(n) { buf.floatChannelData![ch][i] = 0.5 * sin(2 * .pi * 440 * Float(i) / Float(sampleRate)) }
        }
        let file = try AVAudioFile(forWriting: url, settings: fmt.settings)
        try file.write(from: buf)
    }
}
