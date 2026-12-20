import Foundation

/// 곡 하나에 대해 저장해 두는 정보: 박자 격자(BPM·첫 박), 큐, 핫큐 4개, 루프.
/// 모르는 칸은 nil(예전 파일이나 아직 정하지 않은 값).
public struct SavedTrack: Codable, Equatable, Sendable {
    public var bpm: Double?
    public var firstBeat: Double?
    public var cuePoint: Double?
    /// 핫큐 4개(초). 빈 핫큐는 null
    public var hotCues: [Double?]?
    /// 마지막으로 건 루프(사용자가 직접 끄면 비움)
    public var loop: SavedLoop?
    /// 루프 길이(박)
    public var loopBeats: Double?
    /// 자동 믹스: 이 곡이 들어올 때 시작할 곳(초)
    public var mixIn: Double?
    /// 자동 믹스: 이 곡에서 다음 곡으로 넘기기 시작할 곳(초)
    public var mixOut: Double?
    /// 곡 전체 소리 크기(LUFS). 곡마다 소리 크기 자동 맞추기에 쓴다
    public var loudness: Double?

    public init() {}

    public var beatGrid: BeatGrid? {
        guard let bpm, bpm > 0, bpm.isFinite else { return nil }
        return BeatGrid(bpm: bpm, firstBeat: firstBeat ?? 0)
    }

    public mutating func setBeatGrid(_ g: BeatGrid) {
        bpm = g.bpm
        firstBeat = g.firstBeat
    }
}

public struct SavedLoop: Codable, Equatable, Sendable {
    public var start: Double
    public var end: Double
    public var beats: Double

    public init(_ r: LoopRegion) { start = r.start; end = r.end; beats = r.beats }
    public var region: LoopRegion { LoopRegion(start: start, end: end, beats: beats) }
}

/// 곡별 정보 저장소. 곡 파일 위치(경로)를 열쇠로 JSON 파일 하나에 담는다.
/// 바뀔 때마다 잠깐(0.3초) 모았다가 쓰고, 앱을 끌 때 flush() 로 바로 쓴다.
@MainActor
public final class TrackMemory {
    public nonisolated static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("djjk", isDirectory: true).appendingPathComponent("tracks.json")
    }

    private struct FileBody: Codable {
        var version: Int
        var tracks: [String: SavedTrack]
    }

    public let fileURL: URL
    public private(set) var tracks: [String: SavedTrack] = [:]
    private var savePending = false

    public init(fileURL: URL = TrackMemory.defaultFileURL) {
        self.fileURL = fileURL
        load()
    }

    /// 곡을 가리키는 열쇠(같은 파일이면 같은 글자가 되게 정리한 경로)
    public nonisolated static func key(for url: URL) -> String {
        url.standardizedFileURL.path
    }

    public func saved(for url: URL) -> SavedTrack? { tracks[Self.key(for: url)] }

    /// 곡 정보를 고치고 저장을 예약한다.
    public func update(_ url: URL, _ change: (inout SavedTrack) -> Void) {
        let k = Self.key(for: url)
        var t = tracks[k] ?? SavedTrack()
        change(&t)
        guard tracks[k] != t else { return }
        tracks[k] = t
        scheduleSave()
    }

    /// 예약된 저장을 바로 한다.
    public func flush() {
        guard savePending else { return }
        savePending = false
        write()
    }

    private func scheduleSave() {
        guard !savePending else { return }
        savePending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated { self?.flush() }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let dec = JSONDecoder()
        dec.nonConformingFloatDecodingStrategy = Self.nonFinite.decoding
        if let body = try? dec.decode(FileBody.self, from: data) {
            tracks = body.tracks
        } else {
            // 읽을 수 없는 파일은 덮어쓰지 않게 옆에 옮겨 둔다
            let f = DateFormatter()
            f.dateFormat = "yyyyMMdd-HHmmss"
            let backup = fileURL.deletingLastPathComponent()
                .appendingPathComponent("tracks-읽지못함-\(f.string(from: Date())).json")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
        }
    }

    private nonisolated static let nonFinite = (
        encoding: JSONEncoder.NonConformingFloatEncodingStrategy.convertToString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan"),
        decoding: JSONDecoder.NonConformingFloatDecodingStrategy.convertFromString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
    )

    private func write() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        // 이상한 숫자(NaN·무한대)가 한 곡에 섞여도 전체 저장이 멈추지 않게 글자로 적는다(읽을 때 걸러 냄)
        enc.nonConformingFloatEncodingStrategy = Self.nonFinite.encoding
        guard let data = try? enc.encode(FileBody(version: 1, tracks: tracks)) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
