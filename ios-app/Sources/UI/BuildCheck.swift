import SwiftUI

enum BuildCheck {
    static let repo = "djgdxgfq2k-sys/mini-null-builds"
    struct Commit: Decodable {
        struct Notes: Decodable { let message: String }
        let sha: String
        let commit: Notes
    }
    struct Repo: Decodable { let full_name: String }
    struct Run: Decodable {
        let id: Int
        let run_number: Int
        let head_branch: String
        let head_sha: String
        let status: String
        let conclusion: String?
        let path: String
        let head_repository: Repo
    }
    struct Runs: Decodable { let workflow_runs: [Run] }
    struct Artifact: Decodable { let name: String; let expired: Bool; let size_in_bytes: Int }
    struct Artifacts: Decodable { let artifacts: [Artifact] }
    enum Decision: Equatable { case current, unavailable, unknown, update }
    static func decide(_ run: Run, sha: String, installed: Int?, revision: String?, artifacts: [Artifact]) -> Decision {
        guard sha.count == 40, sha.allSatisfy(\.isHexDigit), run.head_sha == sha,
              run.head_branch == "main", run.head_repository.full_name == repo,
              run.path == ".github/workflows/ios-build.yml", run.status == "completed", run.conclusion == "success",
              artifacts.contains(where: { $0.name == "NullMini-ipa" && !$0.expired && $0.size_in_bytes > 0 }) else { return .unavailable }
        if revision == sha { return .current }
        guard let installed else { return .unknown }
        return run.run_number > installed ? .update : .current
    }
    static func fetch<T: Decodable>(_ path: String) async throws -> T {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/" + path) else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("NullMini-iPad", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

struct BuildCheckView: View {
    private let installed = Bundle.main.object(forInfoDictionaryKey: "NullMiniRun") as? Int
    private let revision = Bundle.main.object(forInfoDictionaryKey: "NullMiniRevision") as? String
    @State private var checking = false
    @State private var message = ""
    @State private var offer: BuildCheck.Run?
    @State private var notes = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let installed { Text("Installierter CI-Build \(installed) · \(revision?.prefix(8) ?? "")") }
            Button("Nach Updates suchen") { Task { await check() } }.disabled(checking)
            if checking { ProgressView() }
            if !message.isEmpty { Text(message) }
            if let offer {
                Text(notes).font(.footnote)
                Text("Am PC die passende IPA vorbereiten und mit Sideloadly signieren. Die App installiert keine unsignierten Dateien.")
                Text("nullmini.cmd --commit \(offer.head_sha)").font(.caption.monospaced()).textSelection(.enabled)
                if let url = URL(string: "https://github.com/\(BuildCheck.repo)/actions/runs/\(offer.id)") {
                    Link("Geprüften Build öffnen", destination: url)
                }
            }
        }.padding()
    }
    @MainActor private func check() async {
        checking = true
        offer = nil
        message = ""
        defer { checking = false }
        do {
            let head: BuildCheck.Commit = try await BuildCheck.fetch("commits/main")
            guard head.sha.count == 40, head.sha.allSatisfy(\.isHexDigit) else { throw URLError(.badServerResponse) }
            let runs: BuildCheck.Runs = try await BuildCheck.fetch("actions/workflows/ios-build.yml/runs?branch=main&head_sha=\(head.sha)&per_page=1")
            guard let run = runs.workflow_runs.first else { message = "Noch kein Build für diese Version."; return }
            let result: BuildCheck.Artifacts = try await BuildCheck.fetch("actions/runs/\(run.id)/artifacts")
            switch BuildCheck.decide(run, sha: head.sha, installed: installed, revision: revision, artifacts: result.artifacts) {
            case .current: message = "Kein neuerer Build."
            case .unknown: message = "Lokaler Build ohne CI-Nummer. Vergleich nicht möglich."
            case .unavailable: message = "Kein erfolgreicher Build mit verfügbarer IPA."
            case .update:
                offer = run
                notes = String(head.commit.message.prefix(2000))
                message = "Build \(run.run_number) verfügbar · Änderungen"
            }
        } catch { message = "Prüfung nicht möglich. Verbindung oder Dienst prüfen." }
    }
}
