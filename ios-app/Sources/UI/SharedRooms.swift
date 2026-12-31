import SwiftUI

struct SharedRoom: Codable, Identifiable {
    let id: String
    let title: String
    let count: Int
    let role: String
}

private final class SharingTransport: NSObject, URLSessionTaskDelegate {
    static let session = URLSession(configuration: .ephemeral, delegate: SharingTransport(), delegateQueue: nil)
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct SharingAPI {
    enum Failure: Error { case denied, rejected }
    let base: URL
    let token: String
    func send<T: Decodable>(_ path: String, _ body: Data? = nil) async throws -> T {
        guard base.scheme == "https", base.host != nil, !token.isEmpty else { throw Failure.denied }
        var request = URLRequest(url: base.appendingPathComponent("shared" + path))
        request.timeoutInterval = 30
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await SharingTransport.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.rejected }
        if [401, 403].contains(http.statusCode) { throw Failure.denied }
        guard http.statusCode == 200 else { throw Failure.rejected }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

@MainActor struct SharedRooms: View {
    let book: LibraryItem
    let directory: URL
    @State private var server: URL?
    @State private var token = ""
    @State private var account = ""
    @State private var rooms: [SharedRoom] = []
    @State private var invitation = ""
    @State private var busy = false
    @State private var status = ""
    @State private var confirm = false
    struct Listing: Decodable { let account: String; let rooms: [SharedRoom] }
    struct Publication: Encodable { let title: String; let pages: [Data] }
    var body: some View {
        NavigationStack {
            List {
                Section("Separates Freigabekonto") {
                    Text(server?.absoluteString ?? "HTTPS-Server in den Sync-Einstellungen einrichten")
                    SecureField("Persönlicher Freigabeschlüssel", text: $token)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .onChange(of: token) { _, _ in rooms = []; account = "" }
                    Button("Verbinden") { run { api in
                        try await refresh(api)
                        try SecureStore.set(api.token, key: "shared." + api.base.absoluteString)
                    } }.disabled(token.isEmpty || server == nil)
                    if busy { ProgressView() }
                    if !status.isEmpty { Text(status) }
                }
                if let server, !account.isEmpty {
                    Section("Geteilt · " + account) {
                        ForEach(rooms) { room in
                            NavigationLink {
                                SharedNotebook(room: room, api: SharingAPI(base: server, token: token), account: account)
                            } label: { Label(room.title + " · " + room.role, systemImage: "person.2") }
                        }
                    }
                    Section("Einladung") {
                        TextField("Einladungslink einfügen", text: $invitation).autocorrectionDisabled().textInputAutocapitalization(.never)
                        Button("Annehmen") { run { api in
                            guard let url = URL(string: invitation), url.scheme == "nullmini", url.host == "invite",
                                  let code = url.fragment, !code.isEmpty else { throw SharingAPI.Failure.rejected }
                            let _: [String: String] = try await api.send("/accept", JSONEncoder().encode(["code": code]))
                            invitation = ""
                            try await refresh(api)
                        } }
                    }
                    Button("Geteilte Kopie erstellen") { confirm = true }
                }
            }.disabled(busy).navigationTitle("Gemeinsame Notizbücher")
                .confirmationDialog("Alle sichtbaren Seiten von „\(book.title)“ als Bilder auf den Freigabeserver laden? Das Original bleibt unabhängig.", isPresented: $confirm, titleVisibility: .visible) {
                    Button("Kopie hochladen") { run { api in
                        var pages: [Data] = []
                        var total = 0
                        for page in book.pages {
                            try Task.checkCancellation()
                            let width = min(900, 1400 * page.size.width / max(1, page.size.height))
                            guard let image = await NotebookThumbnail.image(page: page, directory: directory, width: width, shared: false),
                                  let data = image.jpegData(compressionQuality: 0.85) else { throw SharingAPI.Failure.rejected }
                            total += data.count
                            guard total <= 48 * 1024 * 1024 else { throw SharingAPI.Failure.rejected }
                            pages.append(data)
                        }
                        let _: [String: String] = try await api.send("", JSONEncoder().encode(Publication(title: book.title, pages: pages)))
                        try await refresh(api)
                    } }
                }
        }.onAppear {
            if let url = try? LibrarySyncService.baseURL(), url.scheme == "https" {
                server = url
                token = SecureStore.get("shared." + url.absoluteString)
            }
        }
    }
    func refresh(_ api: SharingAPI) async throws {
        let listing: Listing = try await api.send("")
        rooms = listing.rooms
        account = listing.account
    }
    func run(_ action: @escaping (SharingAPI) async throws -> Void) {
        guard let server else { return }
        busy = true
        status = ""
        Task {
            defer { busy = false }
            do { try await action(SharingAPI(base: server, token: token)) }
            catch { status = "Freigabe fehlgeschlagen. Konto, Verbindung, Größe oder Einladung prüfen." }
        }
    }
}

@MainActor struct SharedNotebook: View {
    let room: SharedRoom
    let api: SharingAPI
    let account: String
    @State private var index = 0
    @State private var image: UIImage?
    @State private var recipient = ""
    @State private var role = "viewer"
    @State private var link = ""
    @State private var status = ""
    struct Page: Decodable { var image: Data; var role: String }
    var body: some View {
        VStack {
            Stepper("Geteilt · Seite \(index + 1) / \(room.count)", value: $index, in: 0...max(0, room.count - 1))
            if room.role == "owner" {
                DisclosureGroup("Zugriff verwalten") {
                    TextField("Kontoname", text: $recipient).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Picker("Zugriff", selection: $role) {
                        Text("Lesen").tag("viewer")
                        Text("Bearbeiten").tag("editor")
                        Text("Entziehen").tag("revoked")
                    }.pickerStyle(.segmented)
                    Button("Zugriff aktualisieren") { grant() }.disabled(recipient.isEmpty)
                    if !link.isEmpty { ShareLink(item: link) { Text("Einladungslink teilen · 24 h") } }
                }.onChange(of: recipient) { _, _ in link = "" }.onChange(of: role) { _, _ in link = "" }
            }
            Text(status).font(.caption)
            if let image {
                LiveNotebook(image: image, api: api, account: account, room: room.id, page: index).id(index)
            } else { Spacer() }
        }.padding().navigationTitle(room.title).task(id: index) {
            image = nil
            do {
                let page: Page = try await api.send("/\(room.id)/pages/\(index)")
                try Task.checkCancellation()
                image = UIImage(data: page.image)
                status = page.role
            } catch { if !Task.isCancelled { status = "Seite nicht verfügbar." } }
        }
    }
    func grant() {
        let target = recipient
        let requested = role
        link = ""
        Task {
            do {
                let result: [String: String] = try await api.send("/\(room.id)/grant", JSONEncoder().encode(["account": target, "role": requested]))
                if target == recipient && requested == role {
                    if let code = result["code"] { link = "nullmini://invite#" + code }
                    status = "Zugriff aktualisiert · " + target
                }
            } catch { status = "Zugriff konnte nicht geändert werden." }
        }
    }
}
