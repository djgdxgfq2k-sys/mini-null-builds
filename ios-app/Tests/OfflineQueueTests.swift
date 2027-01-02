import XCTest
@testable import NullMini

/// Offline queue: durable store, NMZ1 audio codec, overflow spool and the drainer under intermittent drops,
/// app backgrounding/kill and out-of-order reconnects.
@MainActor final class OfflineQueueTests: XCTestCase {
    private var dirs: [URL] = []

    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("oq-" + UUID().uuidString, isDirectory: true)
        dirs.append(url)
        return url
    }

    override func tearDown() {
        dirs.forEach { try? FileManager.default.removeItem(at: $0) }
        dirs = []
        super.tearDown()
    }

    private func waitUntil(_ timeout: TimeInterval = 3, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    private let t0 = Date(timeIntervalSince1970: 1_765_000_000)

    // MARK: Store

    func testQueuedPageIdentitySurvivesRelaunchAndStaysLocal() throws {
        let directory = tempDir()
        let offline = CompanionOfflineSupport(store: OfflineQueueStore(directory: directory),
                                              parkedInk: ParkedInkStore(directory: tempDir()))
        let id = try XCTUnwrap(offline.enqueueInkJob(["type": "write_text", "page_index": 1],
                                                     kind: .inkJob, pageID: "page-local-only"))
        let restored = OfflineQueueStore(directory: directory)
        XCTAssertEqual(restored.item(id)?.metadata["target_page_id"], "page-local-only")
        let data = try XCTUnwrap(restored.payload(for: id))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("page-local-only"))
    }

    func testStoreOrdersByCaptureTimeNotByEnqueueOrder() throws {
        let store = OfflineQueueStore(directory: tempDir())
        try store.enqueue(kind: .scan, payload: Data("b".utf8), id: "item-bbbbbbbb", createdAt: t0.addingTimeInterval(10))
        try store.enqueue(kind: .scan, payload: Data("a".utf8), id: "item-aaaaaaaa", createdAt: t0)
        try store.enqueue(kind: .scan, payload: Data("c".utf8), id: "item-cccccccc", createdAt: t0.addingTimeInterval(10))
        XCTAssertEqual(store.items().map(\.id), ["item-aaaaaaaa", "item-bbbbbbbb", "item-cccccccc"])
        XCTAssertEqual(store.payload(for: "item-aaaaaaaa"), Data("a".utf8))
    }

    func testStoreSurvivesRelaunchAndRequeuesInterruptedSends() throws {
        let dir = tempDir()
        var store: OfflineQueueStore? = OfflineQueueStore(directory: dir)
        try store!.enqueue(kind: .inkJob, payload: Data("job".utf8), id: "ink-00000001", createdAt: t0)
        try store!.enqueue(kind: .audioSegment, payload: Data("aud".utf8), id: "aud-00000001", createdAt: t0)
        store!.markInFlight("ink-00000001")
        store = nil                                                    // app killed while sending
        let relaunched = OfflineQueueStore(directory: dir)
        XCTAssertEqual(relaunched.items().count, 2)
        XCTAssertEqual(relaunched.item("ink-00000001")?.status, .queued)
        XCTAssertEqual(relaunched.item("ink-00000001")?.attempts, 1)
        XCTAssertEqual(relaunched.payload(for: "aud-00000001"), Data("aud".utf8))
    }

    func testConfirmedIDsAreNeverQueuedAgain() throws {
        let store = OfflineQueueStore(directory: tempDir())
        try store.enqueue(kind: .scan, payload: Data([1]), id: "scan-00000001")
        XCTAssertNil(try store.enqueue(kind: .scan, payload: Data([1]), id: "scan-00000001"))   // already queued
        XCTAssertTrue(store.confirm("scan-00000001"))
        XCTAssertNil(try store.enqueue(kind: .scan, payload: Data([1]), id: "scan-00000001"))   // already delivered
        XCTAssertTrue(store.wasConfirmed("scan-00000001"))
        XCTAssertFalse(store.confirm("scan-00000001"))
    }

    func testOrphanPayloadsAreSweptAndMissingPayloadsDropped() throws {
        let dir = tempDir()
        let store = OfflineQueueStore(directory: dir)
        try store.enqueue(kind: .scan, payload: Data([1]), id: "scan-keep0001")
        try store.enqueue(kind: .scan, payload: Data([2]), id: "scan-gone0001")
        let payloads = dir.appendingPathComponent("payloads")
        try FileManager.default.removeItem(at: payloads.appendingPathComponent("scan-gone0001.bin"))
        try Data([9]).write(to: payloads.appendingPathComponent("orphan-123456.bin"))
        let reloaded = OfflineQueueStore(directory: dir)
        XCTAssertEqual(reloaded.items().map(\.id), ["scan-keep0001"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: payloads.appendingPathComponent("orphan-123456.bin").path))
    }

    func testSpaceBudgetDropsOldestAudioButNeverScans() throws {
        let store = OfflineQueueStore(directory: tempDir(), maxBytes: 250)
        try store.enqueue(kind: .scan, payload: Data(count: 100), id: "scan-00000001", createdAt: t0)
        try store.enqueue(kind: .audioSegment, payload: Data(count: 100), id: "aud-00000001", createdAt: t0.addingTimeInterval(1))
        try store.enqueue(kind: .audioSegment, payload: Data(count: 100), id: "aud-00000002", createdAt: t0.addingTimeInterval(2))
        XCTAssertEqual(store.items().map(\.id), ["scan-00000001", "aud-00000002"])
        XCTAssertEqual(store.stats.droppedForSpace, 1)
    }

    // MARK: Codec

    func testSegmentCodecRoundTripIncludingWraparound() throws {
        let samples: [Int16] = [0, 32767, -32768, 32767, -1, 1, -32768, 0, 12345] + (0..<4000).map { Int16(truncatingIfNeeded: $0 * 37) }
        let pcm = samples.map { $0.littleEndian }.withUnsafeBytes { Data($0) }
        let blob = try AudioSegmentCodec.encode(pcm: pcm)
        XCTAssertEqual(blob.prefix(4), Data("NMZ1".utf8))
        let decoded = try AudioSegmentCodec.decode(blob)
        XCTAssertEqual(decoded.pcm, pcm)
        XCTAssertEqual(decoded.sampleRate, 16_000)
        XCTAssertLessThan(try AudioSegmentCodec.encode(pcm: Data(count: 32_000)).count, 300)   // 1 s of silence
    }

    /// Blob produced by the server's reference encoder (`offline_ingest.encode_segment`): same format both ways.
    func testDecodesServerReferenceBlob() throws {
        let blob = try XCTUnwrap(Data(base64Encoded: "Tk1aMYA+AAAGAAAAY2BIYbD4n9zAyMDaAAA="))
        let decoded = try AudioSegmentCodec.decode(blob)
        XCTAssertEqual(AudioSegmentCodec.int16Samples(decoded.pcm), [0, 100, -100, 32767, -32768, 5])
    }

    func testCodecRejectsGarbage() {
        XCTAssertThrowsError(try AudioSegmentCodec.decode(Data("NMZ".utf8)))
        XCTAssertThrowsError(try AudioSegmentCodec.decode(Data("XXXX00000000".utf8)))
        var bad = Data("NMZ1".utf8); bad.append(contentsOf: [0x80, 0x3E, 0, 0, 10, 0, 0, 0, 1, 2, 3])
        XCTAssertThrowsError(try AudioSegmentCodec.decode(bad))
    }

    // MARK: Ring overflow -> spool

    func testRingHandsOverflowToSpoolInsteadOfDropping() {
        let ring = AudioFrameRing(capacity: 3)
        var spilled: [Data] = []
        ring.onOverflow = { spilled.append($0) }
        for i in 0..<6 { ring.push(Data([UInt8(i)])) }
        XCTAssertEqual(spilled, [Data([0]), Data([1]), Data([2])])
        XCTAssertEqual(ring.dropped, 0)
        XCTAssertEqual(ring.pop(), Data([3]))
    }

    func testSpoolWritesTimestampedCompressedSegments() throws {
        let store = OfflineQueueStore(directory: tempDir())
        let spool = AudioOverflowSpool(store: store, framesPerSegment: 3, sessionID: { "ipad-test0001" })
        let frame = { (i: Int) in Data(repeating: UInt8(i), count: 3200) }
        for i in 0..<7 { spool.append(frame(i), capturedAt: t0.addingTimeInterval(Double(i) * 0.1)) }
        spool.flushPartial()
        spool.waitUntilWritten()
        let items = store.items(kinds: [.audioSegment])
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items.map(\.createdAt), [0, 3, 6].map { t0.addingTimeInterval(Double($0) * 0.1) })
        XCTAssertEqual(items.map { $0.metadata["frames"] }, ["3", "3", "1"])
        let first = try AudioSegmentCodec.decode(try XCTUnwrap(store.payload(for: items[0].id)))
        XCTAssertEqual(first.pcm, frame(0) + frame(1) + frame(2))
    }

    // MARK: Drainer

    /// Fake server link: records every id the server *processed* (deduplicated like the real server) and every
    /// raw send attempt.
    final class FakeTransport: OfflineTransport {
        var isReady = true
        var mode: (OfflineQueueItem) -> OfflineDeliveryOutcome = { _ in .delivered }
        var attempts: [String] = []
        var processed: [String] = []
        func deliver(_ item: OfflineQueueItem, payload: Data) async -> OfflineDeliveryOutcome {
            attempts.append(item.id)
            let outcome = mode(item)
            switch outcome {
            case .delivered, .awaitingConfirmation:
                if !processed.contains(item.id) { processed.append(item.id) }
            default: break
            }
            return outcome
        }
    }

    private func makeDrainer(_ store: OfflineQueueStore, _ audio: FakeTransport, _ ink: FakeTransport) -> OfflineQueueDrainer {
        let drainer = OfflineQueueDrainer(store: store, lanes: [
            .init(name: "audio", kinds: [.audioSegment], transport: audio, maxAwaiting: 1),
            .init(name: "ink", kinds: [.scan, .inkJob], transport: ink, maxAwaiting: 2),
        ])
        drainer.backoff = { _ in 3600 }          // no timer retries: the tests drive reconnects explicitly
        return drainer
    }

    func testIntermittentDropsDeliverEverythingOnceInOrder() async throws {
        let store = OfflineQueueStore(directory: tempDir())
        let audio = FakeTransport(), ink = FakeTransport()
        let drainer = makeDrainer(store, audio, ink)
        let ids = (0..<6).map { "aud-0000000\($0)" }
        for (i, id) in ids.enumerated().reversed() {       // enqueued newest first on purpose
            try store.enqueue(kind: .audioSegment, payload: Data([UInt8(i)]), id: id, createdAt: t0.addingTimeInterval(Double(i) * 30))
        }
        var calls = 0
        audio.mode = { _ in calls += 1; return calls % 3 == 0 ? .retryLater("Wi-Fi weg") : .delivered }   // every 3rd send drops
        for _ in 0..<10 where !store.items().isEmpty { await drainer.drain(laneNamed: "audio") }
        XCTAssertEqual(audio.processed, ids)
        XCTAssertTrue(store.items().isEmpty)
        XCTAssertEqual(Set(audio.attempts), Set(ids))
    }

    func testOutOfOrderReconnectEventsNeverDuplicateOrReorder() async throws {
        let store = OfflineQueueStore(directory: tempDir())
        let audio = FakeTransport(), ink = FakeTransport()
        ink.mode = { _ in .awaitingConfirmation }
        let drainer = makeDrainer(store, audio, ink)
        for i in 0..<4 {
            try store.enqueue(kind: i.isMultiple(of: 2) ? .scan : .inkJob, payload: Data("{}".utf8), id: "job-0000000\(i)",
                              createdAt: t0.addingTimeInterval(Double(i)))
        }
        ink.isReady = false
        // Events arrive late, twice and out of order: up, up, down, up.
        drainer.linkChanged(online: true, kinds: [.scan, .inkJob])
        drainer.linkChanged(online: true, kinds: [.scan, .inkJob])
        drainer.linkChanged(online: false, kinds: [.scan, .inkJob])
        ink.isReady = true
        drainer.linkChanged(online: true, kinds: [.scan, .inkJob])
        await waitUntil { ink.attempts.count >= 2 }
        XCTAssertEqual(ink.attempts, ["job-00000000", "job-00000001"])          // window of 2 awaiting confirmation
        // Link drops before the server confirmed anything: both go back in line and are resent with the same ids.
        ink.isReady = false
        drainer.linkChanged(online: false, kinds: [.scan, .inkJob])
        ink.isReady = true
        drainer.linkChanged(online: true, kinds: [.scan, .inkJob])
        await waitUntil { ink.attempts.count >= 4 }
        XCTAssertEqual(Array(ink.attempts.suffix(2)), ["job-00000000", "job-00000001"])
        drainer.confirm("job-00000000"); drainer.confirm("job-00000001")
        drainer.confirm("job-00000001")                                          // duplicate confirmation is harmless
        await waitUntil { store.items(status: .queued).isEmpty }
        drainer.confirm("job-00000002"); drainer.confirm("job-00000003")
        await waitUntil { store.items().isEmpty }
        XCTAssertEqual(ink.processed, ["job-00000000", "job-00000001", "job-00000002", "job-00000003"])
        XCTAssertTrue(store.items().isEmpty)
    }

    func testBackgroundKillMidSendResumesAfterRelaunch() async throws {
        let dir = tempDir()
        let store = OfflineQueueStore(directory: dir)
        let audio = FakeTransport(), ink = FakeTransport()
        ink.mode = { _ in .awaitingConfirmation }
        let drainer = makeDrainer(store, audio, ink)
        try store.enqueue(kind: .scan, payload: Data("{}".utf8), id: "scan-bg000001", createdAt: t0)
        await drainer.drain(laneNamed: "ink")
        XCTAssertEqual(store.item("scan-bg000001")?.status, .inFlight)
        // iOS kills the app in the background before the server answered.
        let relaunched = OfflineQueueStore(directory: dir)
        let ink2 = FakeTransport()
        ink2.processed = ink.processed                                          // the server already had it
        ink2.mode = { item in ink2.processed.contains(item.id) ? .duplicate : .delivered }
        let drainer2 = makeDrainer(relaunched, FakeTransport(), ink2)
        await drainer2.drain(laneNamed: "ink")
        XCTAssertEqual(ink2.attempts, ["scan-bg000001"])
        XCTAssertEqual(ink2.processed, ["scan-bg000001"])                       // processed once in total
        XCTAssertTrue(relaunched.items().isEmpty)
    }

    func testUnconfirmedSendIsRetriedAfterTimeout() async throws {
        let store = OfflineQueueStore(directory: tempDir())
        let ink = FakeTransport()
        ink.mode = { _ in .awaitingConfirmation }
        let drainer = makeDrainer(store, FakeTransport(), ink)
        var clock = t0
        drainer.now = { clock }
        drainer.confirmTimeout = 30
        try store.enqueue(kind: .inkJob, payload: Data("{}".utf8), id: "ink-timeout01", createdAt: t0)
        await drainer.drain(laneNamed: "ink")
        clock = t0.addingTimeInterval(10)
        await drainer.drain(laneNamed: "ink")
        XCTAssertEqual(ink.attempts.count, 1)                                   // still within the timeout
        clock = t0.addingTimeInterval(31)
        await drainer.drain(laneNamed: "ink")
        XCTAssertEqual(ink.attempts, ["ink-timeout01", "ink-timeout01"])        // half-open socket: sent again, same id
    }

    func testRejectedItemIsDiscardedAfterMaxAttemptsAndDoesNotBlockTheLane() async throws {
        let store = OfflineQueueStore(directory: tempDir())
        let audio = FakeTransport()
        audio.mode = { $0.id == "aud-poison01" ? .rejected("422") : .delivered }
        let drainer = makeDrainer(store, audio, FakeTransport())
        drainer.maxAttempts = 3
        try store.enqueue(kind: .audioSegment, payload: Data([0]), id: "aud-poison01", createdAt: t0)
        try store.enqueue(kind: .audioSegment, payload: Data([1]), id: "aud-good0001", createdAt: t0.addingTimeInterval(1))
        for _ in 0..<5 where !store.items().isEmpty { await drainer.drain(laneNamed: "audio") }
        XCTAssertEqual(audio.attempts.filter { $0 == "aud-poison01" }.count, 3)
        XCTAssertEqual(audio.processed, ["aud-good0001"])
        XCTAssertEqual(store.stats.failed, 1)
    }

    func testLanesAreIndependent() async throws {
        let store = OfflineQueueStore(directory: tempDir())
        let audio = FakeTransport(), ink = FakeTransport()
        ink.isReady = false                                                     // ink socket down, HTTP fine
        let drainer = makeDrainer(store, audio, ink)
        try store.enqueue(kind: .scan, payload: Data("{}".utf8), id: "scan-lane0001", createdAt: t0)
        try store.enqueue(kind: .audioSegment, payload: Data([1]), id: "aud-lane00001", createdAt: t0.addingTimeInterval(5))
        await drainer.drainAll()
        XCTAssertEqual(audio.processed, ["aud-lane00001"])
        XCTAssertEqual(store.items().map(\.id), ["scan-lane0001"])
    }

    func testHTTPOutcomeMapping() {
        XCTAssertEqual(OfflineAudioUploadTransport.outcome(status: 200, body: Data(#"{"status":"stored"}"#.utf8)), .delivered)
        XCTAssertEqual(OfflineAudioUploadTransport.outcome(status: 200, body: Data(#"{"status":"duplicate"}"#.utf8)), .duplicate)
        if case .rejected = OfflineAudioUploadTransport.outcome(status: 422, body: Data()) {} else { XCTFail("422 should reject") }
        for code in [0, 401, 404, 500, 503] {
            if case .retryLater = OfflineAudioUploadTransport.outcome(status: code, body: Data()) {} else { XCTFail("\(code) must keep the audio") }
        }
    }

    // MARK: Parked ink

    func testParkedInkPersistsPerNotebookAndDedups() {
        let store = ParkedInkStore(directory: tempDir())
        let frame: [String: Any] = ["type": "ink_strokes", "seq": 4, "job_id": "j1", "group_id": "g", "page_index": 2, "strokes": []]
        store.park(frame, notebook: "BookA")
        store.park(frame, notebook: "BookA")
        XCTAssertEqual(store.frames(notebook: "BookA").count, 1)
        XCTAssertEqual(store.frames(notebook: "BookA").first?["replay"] as? Bool, true)
        XCTAssertTrue(store.frames(notebook: "BookB").isEmpty)
        store.remove(keys: [ParkedInkStore.key(for: frame)], notebook: "BookA")
        XCTAssertTrue(store.frames(notebook: "BookA").isEmpty)
    }
}
