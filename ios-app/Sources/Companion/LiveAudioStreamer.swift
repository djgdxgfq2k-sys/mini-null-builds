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

    init(capacity: Int = 600) { self.capacity = max(1, capacity) }   // 600 x 100 ms = 60 s

    var count: Int { lock.lock(); defer { lock.unlock() }; return frames.count - head }
    var dropped: Int { lock.lock(); defer { lock.unlock() }; return droppedFrames }

    func push(_ frame: Data) {
        lock.lock(); defer { lock.unlock() }
        if frames.count - head >= capacity { head += 1; droppedFrames += 1 }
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
    private let ring: AudioFrameRing
    private weak var socket: CompanionSocket?
    private var engine: AVAudioEngine?
    private var observers: [NSObjectProtocol] = []
    private var engineObserver: NSObjectProtocol?
    private var wanted = false
    private var flushing = false
    private var restartTask: Task<Void, Never>?
    private var restartAttempts = 0

    init(socket: CompanionSocket, bufferSeconds: Int = 60) {
        self.socket = socket
        ring = AudioFrameRing(capacity: max(10, bufferSeconds * 10))
    }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    var isStreaming: Bool { state == .streaming }

    func start() async {
        guard !wanted else { return }
        wanted = true
        state = .starting
        guard await AVAudioApplication.requestRecordPermission() else { fail("Mikrofonzugriff wurde verweigert. Erlaube ihn in den iPad-Einstellungen."); return }
        installObservers()
        do { try configureSessionAndEngine() } catch { fail(error.localizedDescription) }
    }

    func stop() {
        wanted = false
        restartTask?.cancel(); restartTask = nil
        tearDownEngine()
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        if let engineObserver { NotificationCenter.default.removeObserver(engineObserver) }; engineObserver = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        socket?.sendJSON(["type": "flush"])        // lets the server finish the last utterance
        state = .stopped; levelDB = -90
    }

    /// The socket (re)connected: send everything buffered while it was down, oldest first.
    func socketConnected() { flush() }

    // MARK: Engine

    private func configureSessionAndEngine() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .allowBluetooth])
        try? session.setPreferredSampleRate(Self.sampleRate)
        try session.setActive(true)
        try buildEngine()
    }

    private func buildEngine() throws {
        tearDownEngine()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let hardware = input.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0,
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: hardware, to: target) else { throw AudioStreamError.noMicrophone }
        let processor = AudioTapProcessor(converter: converter, target: target, ring: ring) { [weak self] produced, level in
            Task { @MainActor in self?.tapped(produced: produced, level: level) }
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: hardware) { buffer, _ in processor.process(buffer) }
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); throw error }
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
            while let socket = self.socket, socket.state == .connected, let frame = self.ring.pop() {
                if await socket.sendBinary(frame) == false { self.ring.pushFront(frame); break }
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
                try AVAudioSession.sharedInstance().setActive(true)
                try self.buildEngine()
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
        tearDownEngine()
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        state = .failed(message)
    }
}

enum AudioStreamError: LocalizedError {
    case noMicrophone
    var errorDescription: String? { "Kein Mikrofon gefunden." }
}
