import XCTest
@testable import NullMini

final class ServerRoutingTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "ServerRoutingTests"
    private let lan = ServerEndpoint.lanDefault
    private let tail = ServerEndpoint(host: "100.101.102.103", port: 8088, tls: false)

    override func setUp() { defaults = UserDefaults(suiteName: suite); defaults.removePersistentDomain(forName: suite) }
    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    // MARK: Addresses

    func testNormalisesTypedAddresses() {
        for raw in ["192.168.0.12", " 192.168.0.12:8088 ", "http://192.168.0.12:8088/", "ws://192.168.0.12:8088/ws/ink?x=1", "HTTP://192.168.0.12"] {
            XCTAssertEqual(ServerEndpoint.parse(raw), lan, raw)
        }
        XCTAssertEqual(ServerEndpoint.parse("https://mini.tail1.ts.net"), ServerEndpoint(host: "mini.tail1.ts.net", port: 443, tls: true))
        XCTAssertEqual(ServerEndpoint.parse("10.0.0.5:9000")?.port, 9000)
        for raw in ["", "   ", "http://", "ftp://192.168.0.12", "192.168.0.12:abc", "192.168.0.12:99999", "zwei wörter"] {
            XCTAssertNil(ServerEndpoint.parse(raw), raw)
        }
        XCTAssertEqual(lan.urlString, "http://192.168.0.12:8088")
        XCTAssertEqual(lan.url(path: "/ws/ink", webSocket: true)?.absoluteString, "ws://192.168.0.12:8088/ws/ink")
    }

    func testRouteFollowsTheAddress() {
        XCTAssertEqual(lan.route, .lan)
        XCTAssertEqual(tail.route, .tailscale)
        XCTAssertEqual(ServerEndpoint(host: "mini.tail1.ts.net", port: 443, tls: true).route, .tailscale)
        XCTAssertEqual(ServerEndpoint(host: "100.10.0.1", port: 8088, tls: false).route, .lan, "outside 100.64.0.0/10")
    }

    // MARK: Settings

    func testFreshInstallUsesLAN() {
        XCTAssertEqual(AgentSettings.candidates(defaults), [lan])
    }

    func testMigratesLegacyPort8000Once() {
        defaults.set("100.95.154.45", forKey: AgentSettings.hostKey); defaults.set(8000, forKey: AgentSettings.portKey)
        XCTAssertEqual(AgentSettings.candidates(defaults), [lan])
        // A port chosen later on purpose stays.
        AgentSettings.save(primary: ServerEndpoint(host: "10.0.0.5", port: 8000, tls: false), to: defaults)
        XCTAssertEqual(AgentSettings.primary(defaults).port, 8000)
    }

    func testMigratesURLStoredWithPort8000() {
        defaults.set("http://192.168.0.40:8000", forKey: AgentSettings.hostKey)
        XCTAssertEqual(AgentSettings.primary(defaults), lan)
    }

    func testSavedTailscaleAddressBecomesFallback() {
        defaults.set(tail.host, forKey: AgentSettings.hostKey); defaults.set(8088, forKey: AgentSettings.portKey)
        XCTAssertEqual(AgentSettings.candidates(defaults), [lan, tail])
    }

    func testLearnsTailscaleAddressUnlessTypedByHand() {
        let probe = ServerProbe(endpoint: lan, millis: 3, tailscaleIP: tail.host)
        AgentSettings.learn(probe, defaults: defaults)
        XCTAssertEqual(AgentSettings.candidates(defaults), [lan, tail])
        let typed = ServerEndpoint(host: "mini.tail1.ts.net", port: 8088, tls: false)
        AgentSettings.save(tailscale: typed, to: defaults)
        AgentSettings.learn(probe, defaults: defaults)
        XCTAssertEqual(AgentSettings.tailscale(defaults), typed)
    }

    func testTokenTravelsInHeaderAndQueryOnlyWhenSet() throws {
        var request = URLRequest(url: try XCTUnwrap(lan.url(path: "/health")))
        CompanionConfig(host: lan.host, port: lan.port, token: "", tls: false).authorize(&request)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.url?.query)
        CompanionConfig(host: lan.host, port: lan.port, token: "abc", tls: false).authorize(&request)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        XCTAssertEqual(request.url?.query, "token=abc")
        XCTAssertEqual(AgentSettings(host: lan.host, port: lan.port, token: "abc").url?.absoluteString, "ws://192.168.0.12:8088/ws/note-agent?token=abc")
    }

    // MARK: Failover

    private func router(up: Set<ServerEndpoint>, headStart: Duration = .milliseconds(20), slow: [ServerEndpoint: Duration] = [:]) -> ServerRouter {
        let candidates = [lan, tail]
        return ServerRouter(headStart: headStart, candidates: { candidates }, learn: { _ in }) { endpoint in
            if let delay = slow[endpoint] { try? await Task.sleep(for: delay) }
            return up.contains(endpoint) ? .success(ServerProbe(endpoint: endpoint, millis: 1)) : .failure(ServerProbeFailure(endpoint: endpoint, message: "aus"))
        }
    }

    func testPrefersLANWhenBothAnswer() async {
        let router = router(up: [lan, tail], headStart: .milliseconds(500))
        let winner = await router.resolve()
        XCTAssertEqual(winner?.endpoint, lan)
        XCTAssertEqual(router.active, lan)
    }

    func testFailsOverToTailscale() async {
        let router = router(up: [tail])
        let report = await router.test()
        XCTAssertEqual(report.winner?.endpoint, tail)
        XCTAssertEqual(router.active?.route, .tailscale)
    }

    func testHangingLANDoesNotBlockTailscale() async {
        let router = router(up: [lan, tail], slow: [lan: .seconds(20)])
        let started = Date()
        let winner = await router.resolve()
        XCTAssertEqual(winner?.endpoint, tail)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testReportsEveryFailureWhenUnreachable() async {
        let router = router(up: [])
        let report = await router.test()
        XCTAssertNil(report.winner)
        XCTAssertEqual(Set(report.failures.map(\.endpoint)), [lan, tail])
        XCTAssertNil(router.active)
    }

    func testRetriesOnlyWhatTheServerCannotHaveSeen() {
        XCTAssertTrue(ServerDiagnostics.canRetry(URLError(.cannotConnectToHost), method: "POST"))
        XCTAssertFalse(ServerDiagnostics.canRetry(URLError(.timedOut), method: "POST"))
        XCTAssertTrue(ServerDiagnostics.canRetry(URLError(.timedOut), method: "GET"))
        XCTAssertFalse(ServerDiagnostics.canRetry(CancellationError(), method: "GET"))
    }

    func testProbeRecognisesOurServerOnly() {
        let probe = ServerProbe.parse(["port": 8088, "checkpoint": "ductus-personal-89", "tailscale_ip": "100.101.102.103", "auth_required": false], endpoint: lan, millis: 4)
        XCTAssertEqual(probe?.checkpoint, "ductus-personal-89")
        XCTAssertEqual(probe?.tailscaleIP, "100.101.102.103")
        XCTAssertNil(ServerProbe.parse(["login": true], endpoint: lan, millis: 4))
    }
}
