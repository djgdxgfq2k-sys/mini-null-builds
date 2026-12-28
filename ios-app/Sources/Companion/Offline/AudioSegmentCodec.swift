import Foundation

/// `NMZ1` audio segment: `"NMZ1"` + UInt32 LE sample rate + UInt32 LE sample count + raw DEFLATE (RFC 1951,
/// what `NSData.compressed(using: .zlib)` produces) of delta-coded Int16 LE samples (`d[i] = s[i] &- s[i-1]`).
/// Lossless; speech shrinks moderately, classroom silence shrinks to almost nothing. The server decoder is
/// `dell-server/offline_ingest.py` (`decode_segment`).
enum AudioSegmentCodec {
    static let magic = Data("NMZ1".utf8)
    static let headerSize = 12

    enum CodecError: Error { case tooShort, badMagic, corrupt }

    static func encode(pcm: Data, sampleRate: Int = 16_000) throws -> Data {
        let samples = int16Samples(pcm)
        var deltas = [Int16](repeating: 0, count: samples.count)
        var previous: Int16 = 0
        for i in samples.indices {
            deltas[i] = (samples[i] &- previous).littleEndian
            previous = samples[i]
        }
        let raw = deltas.withUnsafeBytes { Data($0) }
        let body = try (raw as NSData).compressed(using: .zlib) as Data
        var out = magic
        appendUInt32(UInt32(sampleRate), to: &out)
        appendUInt32(UInt32(samples.count), to: &out)
        out.append(body)
        return out
    }

    static func decode(_ blob: Data) throws -> (pcm: Data, sampleRate: Int) {
        guard blob.count >= headerSize else { throw CodecError.tooShort }
        guard blob.prefix(4) == magic else { throw CodecError.badMagic }
        let rate = Int(readUInt32(blob, at: 4)), count = Int(readUInt32(blob, at: 8))
        let body = blob.subdata(in: blob.startIndex + headerSize ..< blob.endIndex)
        let raw: Data
        if count == 0 { raw = Data() } else {
            guard let inflated = try? (body as NSData).decompressed(using: .zlib) as Data else { throw CodecError.corrupt }
            raw = inflated
        }
        guard raw.count == count * 2 else { throw CodecError.corrupt }
        let deltas = int16Samples(raw)
        var samples = [Int16](repeating: 0, count: count)
        var previous: Int16 = 0
        for i in 0..<count {
            previous = previous &+ deltas[i]
            samples[i] = previous.littleEndian
        }
        return (samples.withUnsafeBytes { Data($0) }, rate)
    }

    /// Little-endian Int16 samples from bytes (any alignment; a trailing odd byte is ignored).
    static func int16Samples(_ data: Data) -> [Int16] {
        let count = data.count / 2
        var out = [Int16](repeating: 0, count: count)
        out.withUnsafeMutableBytes { dest in
            _ = data.prefix(count * 2).copyBytes(to: dest)
        }
        return out.map { Int16(littleEndian: $0) }
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        let start = data.startIndex + offset
        return data.subdata(in: start ..< start + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian
    }
}

/// Catches the audio that would otherwise fall out of the 60 s in-memory ring while the link is down, groups it
/// into segments (default 30 s), compresses them off the audio thread and queues them on disk with the capture
/// time of their first frame. After the reconnect the drainer uploads them oldest first.
final class AudioOverflowSpool: @unchecked Sendable {
    let store: OfflineQueueStore
    let framesPerSegment: Int
    let frameDuration: TimeInterval
    let sampleRate: Int
    let sessionID: () -> String
    private let lock = NSLock()
    private var frames: [Data] = []
    private var firstCapturedAt: Date?
    private let work = DispatchQueue(label: "studio.nullmini.offline.spool", qos: .utility)
    private(set) var segmentsWritten = 0

    init(store: OfflineQueueStore, framesPerSegment: Int = 300, frameDuration: TimeInterval = 0.1,
         sampleRate: Int = 16_000, sessionID: @escaping () -> String) {
        self.store = store
        self.framesPerSegment = max(1, framesPerSegment)
        self.frameDuration = frameDuration
        self.sampleRate = sampleRate
        self.sessionID = sessionID
    }

    /// One 100 ms PCM frame captured at `capturedAt`. Safe to call from the audio thread (no I/O here).
    func append(_ frame: Data, capturedAt: Date) {
        lock.lock()
        if frames.isEmpty { firstCapturedAt = capturedAt }
        frames.append(frame)
        let full = frames.count >= framesPerSegment ? takeLocked() : nil
        lock.unlock()
        if let full { write(full.frames, capturedAt: full.start) }
    }

    /// Writes what is buffered as a (shorter) segment: before the app is suspended or when the link is back.
    func flushPartial() {
        lock.lock()
        let partial = frames.isEmpty ? nil : takeLocked()
        lock.unlock()
        if let partial { write(partial.frames, capturedAt: partial.start) }
    }

    /// Waits for pending compression work (tests, app suspension).
    func waitUntilWritten() { work.sync {} }

    var bufferedFrames: Int { lock.lock(); defer { lock.unlock() }; return frames.count }

    private func takeLocked() -> (frames: [Data], start: Date) {
        let taken = frames, start = firstCapturedAt ?? Date()
        frames = []; firstCapturedAt = nil
        return (taken, start)
    }

    private func write(_ frames: [Data], capturedAt: Date) {
        let session = sessionID()
        work.async { [self] in
            let pcm = frames.reduce(into: Data()) { $0.append($1) }
            guard let blob = try? AudioSegmentCodec.encode(pcm: pcm, sampleRate: sampleRate) else { return }
            let seconds = Double(frames.count) * frameDuration
            _ = try? store.enqueue(kind: .audioSegment, payload: blob, createdAt: capturedAt,
                                   metadata: ["session_id": session, "seconds": String(format: "%.1f", seconds),
                                              "frames": String(frames.count)])
            segmentsWritten += 1
        }
    }
}
