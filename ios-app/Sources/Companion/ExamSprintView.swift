import SwiftUI

// MARK: Model (pure, unit-tested)

struct SprintCard: Identifiable, Equatable {
    enum Status: String { case open, known, review }
    let id: String
    let q: String
    let a: String
    var status: Status = .open

    static func parse(_ body: [String: Any]) -> [SprintCard] {
        (body["cards"] as? [[String: Any]] ?? []).enumerated().compactMap { n, c in
            guard let q = c["q"] as? String, let a = c["a"] as? String, !q.isEmpty, !a.isEmpty else { return nil }
            return SprintCard(id: (c["id"] as? String) ?? "c\(n + 1)", q: q, a: a)
        }
    }
}

struct OperatorQuestion: Identifiable, Equatable {
    let id: String
    let op: String
    let question: String
    let afb: String
    let points: Int
    let expectations: [String]

    static func parse(_ body: [String: Any]) -> [OperatorQuestion] {
        (body["questions"] as? [[String: Any]] ?? []).enumerated().compactMap { n, q in
            guard let op = q["operator"] as? String, let text = q["question"] as? String else { return nil }
            return OperatorQuestion(id: (q["id"] as? String) ?? "q\(n + 1)", op: op, question: text, afb: (q["afb"] as? String) ?? "?",
                                    points: (q["points"] as? NSNumber)?.intValue ?? 0, expectations: q["expectations"] as? [String] ?? [])
        }
    }

    var json: [String: Any] { ["operator": op, "question": question, "afb": afb, "points": points, "expectations": expectations] }
}

struct FeynmanResult: Equatable {
    var concept: String
    var score: Int
    var missing: [String]
    var misconceptions: [String]
    var correction: String

    init?(_ body: [String: Any]) {
        guard let correction = body["correction"] as? String, !correction.isEmpty else { return nil }
        concept = (body["concept"] as? String) ?? ""
        score = (body["score"] as? NSNumber)?.intValue ?? 0
        missing = body["missing"] as? [String] ?? []
        misconceptions = body["misconceptions"] as? [String] ?? []
        self.correction = correction
    }

    func json(explanation: String) -> [String: Any] {
        ["concept": concept, "score": score, "missing": missing, "misconceptions": misconceptions,
         "correction": correction, "explanation": explanation]
    }
}

/// Quick-fire deck: flip, "Got it" / "Review again", then another round with only the review cards.
struct SprintDeck: Equatable {
    private(set) var cards: [SprintCard]
    private(set) var order: [Int]
    private(set) var position = 0
    var flipped = false

    init(_ cards: [SprintCard]) { self.cards = cards; order = Array(cards.indices) }

    var current: SprintCard? { position < order.count ? cards[order[position]] : nil }
    var finished: Bool { current == nil }
    var progress: (done: Int, total: Int) { (min(position, order.count), order.count) }
    var known: Int { cards.filter { $0.status == .known }.count }
    var toReview: [SprintCard] { cards.filter { $0.status == .review } }

    mutating func mark(_ status: SprintCard.Status) {
        guard position < order.count else { return }
        cards[order[position]].status = status
        position += 1
        flipped = false
    }

    /// Next round with only the cards marked "Review again" (they reset to open).
    mutating func restartWithReview() {
        order = cards.indices.filter { cards[$0].status == .review }
        for i in order { cards[i].status = .open }
        position = 0; flipped = false
    }

    var json: [[String: Any]] {
        cards.map { ["q": $0.q, "a": $0.a, "status": $0.status == .review ? "review" : ($0.status == .known ? "known" : "open")] }
    }
}

// MARK: View

@MainActor struct ExamSprintView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case flashcards, operators, feynman
        var id: String { rawValue }
        var title: String { switch self { case .flashcards: return "Karteikarten"; case .operators: return "Operatoren"; case .feynman: return "Feynman-Check" } }
    }

    @ObservedObject var controller: CompanionController
    var onClose: () -> Void

    @AppStorage("nullmini.sprint.subject") private var subject = ""
    @AppStorage("nullmini.sprint.language") private var language = "auto"
    @State private var mode: Mode = .flashcards
    @State private var includePage = true
    @State private var count = 8
    @State private var loading = false
    @State private var error = ""
    @State private var info = ""
    @State private var deck: SprintDeck?
    @State private var questions: [OperatorQuestion] = []
    @State private var revealed: Set<String> = []
    @State private var concept = ""
    @State private var explanation = ""
    @State private var feynman: FeynmanResult?

    var body: some View {
        NavigationStack {
            Form {
                setupSection
                if !error.isEmpty { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(CompanionStyle.bad) } }
                switch mode {
                case .flashcards: if let deck { flashcardSection(deck) }
                case .operators: if !questions.isEmpty { operatorSection }
                case .feynman: feynmanSection
                }
                if canSave {
                    Section {
                        Button { Task { await save() } } label: { Label("In Obsidian speichern", systemImage: "square.and.arrow.down.on.square") }
                            .disabled(loading)
                        if !info.isEmpty { Text(info).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
            }
            .navigationTitle("Exam Sprint")
            .scrollContentBackground(.hidden)
            .background(CompanionStyle.card.ignoresSafeArea())
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fertig", action: onClose) } }
        }
    }

    @State private var showOptions = false

    /// Mode + one start button. Language, subject, page and count are folded away under "Optionen".
    private var setupSection: some View {
        Section {
            Picker("Modus", selection: $mode) { ForEach(Mode.allCases) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented).labelsHidden()
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            DisclosureGroup("Optionen", isExpanded: $showOptions) {
                Toggle("Aktuelle Seite einbeziehen", isOn: $includePage)
                if mode != .feynman { Stepper("Anzahl: \(count)", value: $count, in: 3...20) }
                Picker("Sprache", selection: $language) { Text("Wie Material").tag("auto"); Text("Deutsch").tag("de"); Text("English").tag("en") }
                TextField("Fach (für Obsidian)", text: $subject)
            }
            if mode != .feynman {
                Button { Task { await generate() } } label: {
                    HStack {
                        if loading { ProgressView().tint(.white) }
                        Label(loading ? "Erstelle …" : "Sprint starten", systemImage: "bolt.fill").font(CompanionStyle.label)
                    }
                    .frame(maxWidth: .infinity).frame(height: CompanionStyle.controlHeight)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                .disabled(loading)
            }
        } footer: {
            Text(mode == .feynman ? "Erkläre einen Begriff, die KI prüft, was fehlt." :
                    "Aus der Mitschrift der Stunde\(includePage ? " und der aktuellen Seite" : "").")
        }
    }

    // Flashcards
    private func flashcardSection(_ deck: SprintDeck) -> some View {
        Section("Karte \(min(deck.progress.done + 1, deck.progress.total)) von \(deck.progress.total)") {
            if let card = deck.current {
                ZStack {
                    RoundedRectangle(cornerRadius: CompanionStyle.cardRadius, style: .continuous).fill(deck.flipped ? CompanionStyle.ok.opacity(0.16) : CompanionStyle.accent.opacity(0.16))
                    Text(deck.flipped ? card.a : card.q).font(.title3.weight(.semibold)).multilineTextAlignment(.center).padding(20)
                        .rotation3DEffect(.degrees(deck.flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0))
                }
                .frame(minHeight: 180)
                .rotation3DEffect(.degrees(deck.flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0))
                .animation(.easeInOut(duration: 0.3), value: deck.flipped)
                .contentShape(Rectangle())
                .onTapGesture { self.deck?.flipped.toggle() }
                .accessibilityAddTraits(.isButton).accessibilityHint("Tippen zum Umdrehen")
                HStack {
                    Button { self.deck?.mark(.review) } label: { Label("Nochmal", systemImage: "arrow.uturn.backward") }
                        .buttonStyle(.bordered).tint(.orange)
                    Spacer()
                    Button { self.deck?.mark(.known) } label: { Label("Gewusst", systemImage: "checkmark") }
                        .buttonStyle(.borderedProminent).tint(.green)
                }
            } else {
                Text("Runde fertig: \(deck.known) gewusst, \(deck.toReview.count) zum Wiederholen.").font(.headline)
                if !deck.toReview.isEmpty {
                    Button("Nur die Wiederholungskarten nochmal") { self.deck?.restartWithReview() }
                }
            }
        }
    }

    // Operatoren
    private var operatorSection: some View {
        Section("Prüfungsfragen") {
            ForEach(questions) { q in
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(q.op) \(q.question)").font(.body.weight(.semibold))
                    Text("AFB \(q.afb) · \(q.points) P.").font(.caption).foregroundStyle(.secondary)
                    if revealed.contains(q.id) {
                        ForEach(q.expectations, id: \.self) { Text("• \($0)").font(.callout) }
                    } else {
                        Button("Erwartungshorizont aufdecken") { revealed.insert(q.id) }.font(.callout)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    // Feynman
    private var feynmanSection: some View {
        Section("Erklär es in eigenen Worten") {
            TextField("Begriff, z.B. Osmose", text: $concept)
            TextEditor(text: $explanation).frame(minHeight: 140)
                .overlay(alignment: .topLeading) {
                    if explanation.isEmpty { Text("Tippen oder diktieren (Mikrofon auf der Tastatur) …").foregroundStyle(.tertiary).padding(8).allowsHitTesting(false) }
                }
            if !controller.transcript.isEmpty {
                Button("Letzte Mitschrift übernehmen") { explanation = controller.transcript }
            }
            Button { Task { await grade() } } label: { Label(loading ? "Prüfe …" : "Erklärung prüfen", systemImage: "checkmark.seal") }
                .disabled(loading || explanation.trimmingCharacters(in: .whitespacesAndNewlines).count < 15)
            if let r = feynman {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Score: \(r.score)/100").font(.headline).foregroundStyle(r.score >= 70 ? Color.green : (r.score >= 40 ? Color.orange : Color.red))
                    if !r.missing.isEmpty { Text("Fehlende Verknüpfungen").font(.subheadline.weight(.semibold)); ForEach(r.missing, id: \.self) { Text("• \($0)") } }
                    if !r.misconceptions.isEmpty { Text("Fehlvorstellungen").font(.subheadline.weight(.semibold)); ForEach(r.misconceptions, id: \.self) { Text("• \($0)") } }
                    Text("Korrektur").font(.subheadline.weight(.semibold)); Text(r.correction)
                }
            }
        }
    }

    private var canSave: Bool {
        switch mode {
        case .flashcards: return deck != nil
        case .operators: return !questions.isEmpty
        case .feynman: return feynman != nil
        }
    }

    // MARK: Server

    private func material() async -> [String: Any] {
        var body: [String: Any] = ["language": language, "use_transcript": true]
        if includePage, let b64 = await controller.currentPageImageBase64() { body["image_b64"] = b64 }
        return body
    }

    private func generate() async {
        loading = true; error = ""; info = ""
        defer { loading = false }
        var body = await material()
        body["mode"] = mode == .operators ? "operators" : "flashcards"
        body["count"] = count
        do {
            let (result, _) = try await CompanionHTTP.request("/companion/exam-sprint", method: "POST", json: body, timeout: 120)
            if mode == .operators { questions = OperatorQuestion.parse(result); revealed = [] } else { deck = SprintDeck(SprintCard.parse(result)) }
        } catch let failure { error = failure.localizedDescription }
    }

    private func grade() async {
        loading = true; error = ""; info = ""
        defer { loading = false }
        var body = await material()
        body["concept"] = concept; body["explanation"] = explanation
        do {
            let (result, _) = try await CompanionHTTP.request("/companion/exam-sprint/feynman", method: "POST", json: body, timeout: 90)
            feynman = FeynmanResult(result)
            if feynman == nil { error = "Bewertung unvollständig." }
        } catch let failure { error = failure.localizedDescription }
    }

    private func save() async {
        loading = true; error = ""
        defer { loading = false }
        var body: [String: Any] = ["subject": subject, "title": "Exam Sprint"]
        switch mode {
        case .flashcards: body["cards"] = deck?.json ?? []
        case .operators: body["questions"] = questions.map(\.json)
        case .feynman: body["feynman"] = feynman?.json(explanation: explanation) ?? [:]
        }
        do {
            let (result, _) = try await CompanionHTTP.request("/companion/exam-sprint/save", method: "POST", json: body, timeout: 20)
            let name = (result["path"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
            info = "Gespeichert: \(name)"
        } catch let failure { error = failure.localizedDescription }
    }
}
