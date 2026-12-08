import Foundation

/// One recorded lecture on disk: `<id>.wav` (16 kHz mono PCM16, the exact blocks sent to the server) plus a
/// `<id>.json` sidecar with the clock, bookmarks and AI-ink spans. Writing happens on a private serial queue so
/// the main actor (Pencil input) never waits for the disk.
final class LectureRecorder: @unchecked Sendable {
    struct Sidecar: Codable, Equatable {
        var id: String
        var title: String
        var clock: LectureClock
        var bookmarks: [LectureBookmark]
        var spans: [InkAudioSpan]
    }

    static let sampleRate = 16_000
    let id: String
    let audioURL: URL
    let sidecarURL: URL

    private let queue = DispatchQueue(label: "nullmini.lecture.recorder", qos: .utility)
    private var handle: FileHandle?
    private var dataBytes: UInt32 = 0
    private var sinceHeader = 0

    init(id: String = LectureRecorder.makeID(), directory: URL = LectureRecorder.directory) {
        self.id = id
        audioURL = directory.appendingPathComponent(id + ".wav")
        sidecarURL = directory.appendingPathComponent(id + ".json")
        queue.sync { self.open(directory) }
    }

    deinit { try? handle?.close() }

    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Lectures", isDirectory: true)
    }

    static func makeID(date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        return "lecture-" + f.string(from: date)
    }

    /// The canonical 44-byte header of a PCM16 mono WAV file with `dataBytes` of samples.
    static func wavHeader(dataBytes: UInt32, sampleRate: Int = sampleRate) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { var le = v.littleEndian; d.append(Data(bytes: &le, count: 4)) }
        func u16(_ v: UInt16) { var le = v.littleEndian; d.append(Data(bytes: &le, count: 2)) }
        d.append(Data("RIFF".utf8)); u32(36 &+ dataBytes); d.append(Data("WAVE".utf8))
        d.append(Data("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(Data("data".utf8)); u32(dataBytes)
        return d
    }

    private func open(_ directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: audioURL.path) {
            FileManager.default.createFile(atPath: audioURL.path, contents: Self.wavHeader(dataBytes: 0))
        }
        handle = try? FileHandle(forUpdating: audioURL)
        if let size = try? handle?.seekToEnd(), size >= 44 { dataBytes = UInt32(clamping: size - 44) }
    }

    /// Appends one PCM16 block. The header is rewritten about once a second so the file always plays.
    func append(_ pcm: Data) {
        queue.async { [self] in
            guard let handle else { return }
            do {
                try handle.seekToEnd()
                try handle.write(contentsOf: pcm)
                dataBytes &+= UInt32(clamping: pcm.count)
                sinceHeader += 1
                if sinceHeader >= 10 { writeHeader(); sinceHeader = 0 }
            } catch { /* disk full: keep the lecture as far as it got */ }
        }
    }

    private func writeHeader() {
        guard let handle else { return }
        try? handle.seek(toOffset: 0)
        try? handle.write(contentsOf: Self.wavHeader(dataBytes: dataBytes))
    }

    /// Makes everything written so far readable (call before playing).
    func sync() { queue.sync { writeHeader(); try? handle?.synchronize() } }

    func save(_ sidecar: Sidecar) {
        queue.async { [sidecarURL] in
            let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970
            if let data = try? encoder.encode(sidecar) { try? data.write(to: sidecarURL, options: .atomic) }
        }
    }

    func close() { queue.sync { writeHeader(); try? handle?.close(); handle = nil } }

    /// All saved lectures (sidecars only; small), oldest first.
    static func loadAll(directory: URL = LectureRecorder.directory) -> [Sidecar] {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? decoder.decode(Sidecar.self, from: $0) } }
    }

    static func audioURL(id: String, directory: URL = LectureRecorder.directory) -> URL {
        directory.appendingPathComponent(id + ".wav")
    }
}
