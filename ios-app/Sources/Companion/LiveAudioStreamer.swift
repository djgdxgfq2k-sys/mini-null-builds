import AVFoundation
import Combine
import Foundation
import UIKit

/// Bounded FIFO of 100 ms PCM frames. While the link is down the streamer keeps recording into this buffer;
/// when it is full the OLDEST frame is dropped (the freshest speech matters most). Thread safe: the audio
/// thread pushes, the main actor pops.
final class AudioFrameRing: @unchecked Sendable {
    let capacity: Int
    private let lock = NSLock()
    private var frames: [Data] = []
    private var head = 0
    private var droppedFrames = 0
    private var overflow: ((Data) -> Void)?

    init(capacity: Int = 600) { self.capacity = max(1, capacity) }   // 600 x 100 ms = 60 s

    /// Offline queue: receives the oldest frame instead of dropping it when the ring is full (called on the
    /// audio thread, under the ring's lock: must not block).
    var onOverflow: ((Data) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return overflow }
        set { lock.lock(); overflow = newValue; lock.unlock() }
    }

    var count: Int { lock.lock(); defer { lock.unlock() }; return frames.count - head }
    var dropped: Int { lock.lock(); defer { lock.unlock() }; return droppedFrames }

    func push(_ frame: Data) {
        lock.lock(); defer { lock.unlock() }
        if frames.count - head >= capacity {
            let oldest = frames[head]
            head += 1
            if let overflow { overflow(oldest) } else { droppedFrames += 1 }
        }
        frames.append(frame)
        compact()
    }

    func pop() -> Data? {
        lock.lock(); defer { lock.unlock() }
        guard head < frames.count else { return nil }
        let frame = frames[head]; head += 1
        compact()
        return frame
    }

    /// Puts a frame back at the front after a failed send. When the buffer is full that frame is the oldest, so it is dropped.
    func pushFront(_ frame: Data) {
        lock.lock(); defer { lock.unlock() }
        if frames.count - head >= capacity { droppedFrames += 1; return }
        if head > 0 { head -= 1; frames[head] = frame } else { frames.insert(frame, at: 0) }
    }

    func removeAll() { lock.lock(); frames.removeAll(); head = 0; lock.unlock() }

    private func compact() {
        if head > 64, head * 2 > frames.count { frames.removeFirst(head); head = 0 }
    }
}

/// M17: numbers every audio frame (`"NMA2"` + UInt32 LE seq + PCM) and keeps the last frames that were handed to
/// the socket. A send into a half-open link "succeeds" locally but never arrives, so after a reconnect the server
/// reports the last seq it accepted (`hello_ack.audio_seq`) and we resend everything newer. The server drops
/// seqs it has already seen, so a resend never produces a duplicate transcript.
struct AudioSeqWindow {
    static let magic = Data("NMA2".utf8)
    let capacity: Int
    private(set) var nextSeq: UInt32 = 1
    private(set) var inflight: [(seq: UInt32, frame: Data)] = []

    init(capacity: Int = 100) { self.capacity = max(1, capacity) }   // 100 x 100 ms = 10 s ≈ half-open detection time

    /// Wraps one PCM frame with the header and remembers it until the server confirms a later seq.
    mutating func wrap(_ pcm: Data) -> Data {
        let seq = nextSeq
        nextSeq &+= 1
        if nextSeq == 0 { nextSeq = 1 }
        var frame = Self.magic
        var le = seq.littleEndian
        withUnsafeBytes(of: &le) { frame.append(contentsOf: $0) }
        frame.append(pcm)
        inflight.append((seq, frame))
        if inflight.count > capacity { inflight.removeFirst(inflight.count - capacity) }
        return frame
    }

    /// Frames to resend after a reconnect. `reset` = new server session: it never saw our old frames and has no
    /// context for them, so they are dropped instead of replayed.
    mutating func framesToResend(serverAudioSeq: Int, reset: Bool) -> [Data] {
        if reset { inflight.removeAll(); return [] }
        inflight.removeAll { Int($0.seq) <= serverAudioSeq }
        return inflight.map { $0.frame }
    }

    static func seq(of frame: Data) -> UInt32? {
        guard frame.count >= 8, frame.prefix(4) == magic else { return nil }
        return frame.subdata(in: frame.startIndex + 4 ..< frame.startIndex + 8).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian
    }
}

/// Cuts a stream of PCM bytes into exact fixed-size frames (default 100 ms = 3200 bytes of 16 kHz mono Int16).
struct PCMFrameChunker {
    let frameBytes: Int
    private var buffer = Data()
    init(frameBytes: Int = 3200) { self.frameBytes = max(2, frameBytes) }

    mutating func append(_ data: Data) -> [Data] {
        buffer.append(data)
        var out: [Data] = []
        while buffer.count >= frameBytes {
            out.append(Data(buffer.prefix(frameBytes)))
            buffer.removeFirst(frameBytes)
        }
        return out
    }
    var pendingBytes: Int { buffer.count }
}

enum PCMConversion {
    /// Float samples (-1 … 1) -> little-endian Int16. Values outside the range are clipped.
    static func int16LE(from samples: [Float]) -> Data {
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            var value = Int16((max(-1, min(1, sample)) * 32767).rounded()).littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        return data
    }

    /// Level in dBFS (-90 … 0) of a sample block, for the HUD meter.
    static func levelDB(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return -90 }
        let meanSquare = samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)
        return max(-90, 20 * log10(sqrt(meanSquare) + 1e-9))
    }
}

/// Runs on the audio thread: resamples hardware buffers to 16 kHz mono, converts to Int16, cuts 100 ms frames
/// and pushes them into the ring. No allocations of note beyond the conversion; no main-thread hops except the notify.
final class AudioTapProcessor: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let target: AVAudioFormat
    private let ring: AudioFrameRing
    private var chunker = PCMFrameChunker()
    private let notify: @Sendable (_ producedFrames: Int, _ levelDB: Float) -> Void

    init(converter: AVAudioConverter, target: AVAudioFormat, ring: AudioFrameRing, notify: @escaping @Sendable (Int, Float) -> Void) {
        self.converter = converter; self.target = target; self.ring = ring; self.notify = notify
    }

    func process(_ buffer: AVAudioPCMBuffer) {
        let samples = Self.resample(buffer, with: converter, to: target)
        guard !samples.isEmpty else { return }
        let frames = chunker.append(PCMConversion.int16LE(from: samples))
        for frame in frames { ring.push(frame) }
        notify(frames.count, PCMConversion.levelDB(samples))
    }

    static func resample(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat) -> [Float] {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return [] }
        var supplied = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if supplied { status.pointee = .noDataNow; return nil }
            supplied = true; status.pointee = .haveData; return buffer
        }
        guard error == nil, let channel = output.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }
}

/// Streams the microphone to the server as 16 kHz mono Int16 PCM in ~100 ms binary WebSocket messages.
/// - Frames go through `AudioFrameRing` first, so a dropped connection loses at most the oldest audio beyond 60 s.
/// - Survives AVAudioSession interruptions (calls, Siri), route changes (AirPods, USB), engine configuration
///   changes and foreground/background transitions (needs `UIBackgroundModes: audio`).
/// - Only one `AVAudioEngine` should own the mic: do not run it together with `ClassroomRecorder` or the
///   note-agent push-to-talk (`M3WhisperTranscriber`); the later one will steal the session.
@MainActor final class LiveAudioStreamer: ObservableObject {
    enum State: Equatable { case stopped, starting, streaming, interrupted, failed(String) }

    @Published private(set) var state: State = .stopped
    @Published private(set) var levelDB: Float = -90
    @Published private(set) var bufferedFrames = 0
    @Published private(set) var droppedFrames = 0

    static let sampleRate: Double = 16_000
    /// Every PCM block right after it got its `seq` (lecture recording, `LectureTimeline`). The date is the
    /// estimated capture time of the block (blocks still queued behind it are 100 ms each).
    var onNumberedFrame: ((UInt32, Data, Date) -> Void)?
    /// M16: only one window may own the microphone. Starting a second streamer stops the previous one.
    private static weak var micOwner: LiveAudioStreamer?
    private let ring: AudioFrameRing
    private var window = AudioSeqWindow()
    private weak var socket: CompanionSocket?
    private var engine: AVAudioEngine?
    // L9: `nonisolated(unsafe)` so `deinit` can remove the observers without touching main-actor state.
    // They are only mutated on the main actor; deinit runs when nothing else can reach the object.
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
    nonisolated(unsafe) private var engineObserver: NSObjectProtocol?
    private var wanted = false
    private var flushing = false
    private var pendingResend: [Data] = []
    private var restartTask: Task<Void, Never>?
    private var restartAttempts = 0
    private var buildGeneration = 0

    init(socket: CompanionSocket, bufferSeconds: Int = 60) {
        self.socket = socket
        ring = AudioFrameRing(capacity: max(10, bufferSeconds * 10))
    }
    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        if let engineObserver { NotificationCenter.default.removeObserver(engineObserver) }
    }

    /// Offline queue (`CompanionOfflineSupport`): audio older than the ring goes to disk instead of being dropped.
    var overflowSpool: AudioOverflowSpool? {
        didSet {
            let lag = Double(ring.capacity) * 0.1
            ring.onOverflow = overflowSpool.map { spool -> (Data) -> Void in { frame in spool.append(frame, capturedAt: Date().addingTimeInterval(-lag)) } }
        }
    }

    /// Moves everything still in the in-memory ring to the disk spool (app going to the background while offline).
    func spillBufferedAudio() {
        guard let spool = overflowSpool else { return }
        var remaining = ring.count
        let now = Date()
        while let frame = ring.pop() {
            spool.append(frame, capturedAt: now.addingTimeInterval(-Double(remaining) * 0.1))
            remaining -= 1
        }
        spool.flushPartial()
        bufferedFrames = 0
    }

    /// The streamer that currently owns the mic (for diagnostics).
    static var currentMicOwner: LiveAudioStreamer? { micOwner }

    var isStreaming: Bool { state == .streaming }

    func start() async {
        guard !wanted else { return }
        wanted = true
        state = .starting
        if let other = Self.micOwner, other !== self { other.yieldMicrophone() }
        Self.micOwner = self
        guard await AVAudioApplication.requestRecordPermission() else { fail("Mikrofonzugriff wurde verweigert. Erlaube ihn in den iPad-Einstellungen."); return }
        installObservers()
        do { try await configureSessionAndEngine() } catch { fail(error.localizedDescription) }
    }

    /// Another window started listening: stop here and say why (M16).
    private func yieldMicrophone() {
        stop()
        state = .failed("Mikrofon wird jetzt in einem anderen Fenster verwendet.")
    }

    func stop() {
        wanted = false
        restartTask?.cancel(); restartTask = nil
        tearDownEngine()
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        if let engineObserver { NotificationCenter.default.removeObserver(engineObserver) }; engineObserver = nil
        buildGeneration += 1                         // a build still running in the background is discarded
        if Self.micOwner === self { Self.micOwner = nil }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        socket?.sendJSON(["type": "flush"])        // lets the server finish the last utterance
        state = .stopped; levelDB = -90
    }

    /// The socket (re)connected. First resend frames the server may not have received (M17), then everything
    /// buffered while the link was down, oldest first.
    func socketConnected(_ hello: [String: Any] = [:]) {
        let serverSeq = (hello["audio_seq"] as? NSNumber)?.intValue ?? 0
        let reset = (hello["reset"] as? Bool) == true
        pendingResend = window.framesToResend(serverAudioSeq: serverSeq, reset: reset)
        flush()
    }

    // MARK: Engine

    /// L8: session activation and engine start take tens of ms; run them off the main actor so Pencil input
    /// and the HUD never stall.
    nonisolated private static func activateSession() throws {
        let session = AVAudioSession.sharedInstance()
        var options: AVAudioSession.CategoryOptions = [.mixWithOthers]
        if #available(iOS 26.0, *) { options.insert(.allowBluetoothHFP) } else { options.insert(.allowBluetooth) }
        try session.setCategory(.playAndRecord, mode: .default, options: options)
        try? session.setPreferredSampleRate(16_000)
        try session.setActive(true)
    }

    private func configureSessionAndEngine() async throws {
        try await Task.detached(priority: .userInitiated) { try LiveAudioStreamer.activateSession() }.value
        try await buildEngine()
    }

    private final class EngineBox: @unchecked Sendable {
        let engine: AVAudioEngine
        init(_ engine: AVAudioEngine) { self.engine = engine }
        func discard() { engine.inputNode.removeTap(onBus: 0); engine.stop() }
    }

    nonisolated private static func startEngine(ring: AudioFrameRing, notify: @escaping @Sendable (Int, Float) -> Void) throws -> EngineBox {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let hardware = input.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0,
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: hardware, to: target) else { throw AudioStreamError.noMicrophone }
        let processor = AudioTapProcessor(converter: converter, target: target, ring: ring, notify: notify)
        input.installTap(onBus: 0, bufferSize: 1024, format: hardware) { buffer, _ in processor.process(buffer) }
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); throw error }
        return EngineBox(engine)
    }

    private func buildEngine() async throws {
        tearDownEngine()
        buildGeneration += 1
        let generation = buildGeneration
        let ring = self.ring
        let notify: @Sendable (Int, Float) -> Void = { [weak self] produced, level in
            Task { @MainActor in self?.tapped(produced: produced, level: level) }
        }
        let box = try await Task.detached(priority: .userInitiated) { try LiveAudioStreamer.startEngine(ring: ring, notify: notify) }.value
        // stop() or a newer restart happened while the engine was starting: throw this one away.
        guard generation == buildGeneration, wanted else { box.discard(); return }
        let engine = box.engine
        self.engine = engine
        if let engineObserver { NotificationCenter.default.removeObserver(engineObserver) }
        engineObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.scheduleRestart(reason: "engine configuration changed") }
        }
        state = .streaming
        restartAttempts = 0
    }

    private func tearDownEngine() {
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
    }

    private func tapped(produced: Int, level: Float) {
        levelDB = level
        bufferedFrames = ring.count; droppedFrames = ring.dropped
        if produced > 0 { flush() }
    }

    private func flush() {
        guard !flushing else { return }
        flushing = true
        Task { [weak self] in
            guard let self else { return }
            // Resends first (already numbered). A failed send keeps them in the window for the next reconnect.
            while let socket = self.socket, socket.state == .connected, !self.pendingResend.isEmpty {
                let frame = self.pendingResend.removeFirst()
                if await socket.sendBinary(frame) == false { self.pendingResend.removeAll(); break }
            }
            while let socket = self.socket, socket.state == .connected, let pcm = self.ring.pop() {
                let frame = self.window.wrap(pcm)
                if let seq = AudioSeqWindow.seq(of: frame), let hook = self.onNumberedFrame {
                    hook(seq, pcm, Date().addingTimeInterval(-Double(self.ring.count + 1) * 0.1))
                }
                // On failure the frame stays in `window` and is resent after the reconnect (M17).
                if await socket.sendBinary(frame) == false { break }
            }
            self.flushing = false
            self.bufferedFrames = self.ring.count; self.droppedFrames = self.ring.dropped
        }
    }

    // MARK: Interruptions, route changes, app lifecycle

    private func installObservers() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor in self?.interruption(type: raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)), options: options) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor in self?.routeChanged(reason: raw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.scheduleRestart(reason: "media services reset") }
        })
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.becameForeground() }
        })
    }

    private func interruption(type: AVAudioSession.InterruptionType?, options: UInt?) {
        guard wanted else { return }
        switch type {
        case .began:
            tearDownEngine(); state = .interrupted
        case .ended:
            if AVAudioSession.InterruptionOptions(rawValue: options ?? 0).contains(.shouldResume) { restartAttempts = 0; scheduleRestart(reason: "interruption ended") }
            // Without shouldResume (e.g. a phone call that is still on) the next foreground/route event retries.
        default: break
        }
    }

    private func routeChanged(reason: AVAudioSession.RouteChangeReason?) {
        guard wanted else { return }
        switch reason {
        case .newDeviceAvailable, .oldDeviceUnavailable, .override, .routeConfigurationChange: scheduleRestart(reason: "route changed")
        default: break
        }
    }

    private func becameForeground() {
        guard wanted else { return }
        socket?.reconnectNow()
        if engine?.isRunning != true { restartAttempts = 0; scheduleRestart(reason: "foreground") }
    }

    /// Rebuilds the engine shortly after an event (debounced); retries with a growing delay if the mic is still busy.
    private func scheduleRestart(reason: String) {
        guard wanted else { return }
        restartTask?.cancel()
        let delay = min(5.0, 0.3 * pow(2.0, Double(restartAttempts)))
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.wanted else { return }
            do {
                try await Task.detached(priority: .userInitiated) { try AVAudioSession.sharedInstance().setActive(true) }.value
                try await self.buildEngine()
            } catch {
                self.restartAttempts += 1
                if self.restartAttempts > 6 {
                    // Typically the app is in the background (iOS refuses to start recording there) or another app
                    // holds the mic. Do NOT give up for good (`fail` clears `wanted`): stay interrupted and let the
                    // next foreground / interruption-ended / route event retry with a fresh attempt counter.
                    self.state = .interrupted
                } else { self.state = .interrupted; self.scheduleRestart(reason: reason) }
            }
        }
    }

    private func fail(_ message: String) {
        wanted = false
        buildGeneration += 1
        if Self.micOwner === self { Self.micOwner = nil }
        tearDownEngine()
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        state = .failed(message)
    }
}

enum AudioStreamError: LocalizedError {
    case noMicrophone
    var errorDescription: String? { "Kein Mikrofon gefunden." }
}
