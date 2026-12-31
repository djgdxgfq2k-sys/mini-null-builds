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
        GoodnotesModalContainer(title: "Exam Sprint", onDone: onClose) {
            GoodnotesGroupedCard {
                CompanionSegmentRow(items: Mode.allCases, selection: $mode, tag: { $0 }, title: { $0.title })
            }
            setupSection
            if !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(CompanionStyle.caption).foregroundStyle(CompanionStyle.bad).padding(.horizontal, 18)
            }
            switch mode {
            case .flashcards: if let deck { flashcardSection(deck) }
            case .operators: if !questions.isEmpty { operatorSection }
            case .feynman: feynmanSection
            }
            if canSave {
                GoodnotesModalSection(footer: info.isEmpty ? nil : info) {
                    if subject.trimmingCharacters(in: .whitespaces).isEmpty {
                        GoodnotesTextFieldRow(title: "Fach", placeholder: "z. B. Biologie", text: $subject)
                        GoodnotesCardDivider()
                    }
                    GoodnotesActionRow(title: "In Obsidian speichern", isLoading: loading, disabled: loading) { Task { await save() } }
                }
            }
        }
    }

    @State private var showOptions = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Options folded into one card; the start button is the only thing that stands out.
    private var setupSection: some View {
        GoodnotesModalSection(footer: mode == .feynman ? "Erkläre einen Begriff, die KI prüft, was fehlt." : nil) {
            if mode != .feynman {
                GoodnotesActionRow(title: loading ? "Erstelle …" : "Sprint starten", isLoading: loading, disabled: loading) {
                    Task { await generate() }
                }
                GoodnotesCardDivider()
            }
            Button { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { showOptions.toggle() } } label: {
                HStack {
                    Text("Optionen").font(.body).foregroundStyle(.white)
                    Spacer()
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold))
                        .foregroundStyle(GoodnotesModalTheme.chevron).rotationEffect(.degrees(showOptions ? 180 : 0))
                }
                .padding(.horizontal, 18).frame(minHeight: GoodnotesModalTheme.rowHeight).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showOptions ? "ausgeklappt" : "eingeklappt")
            if showOptions {
                GoodnotesCardDivider()
                GoodnotesToggleRow(title: "Aktuelle Seite einbeziehen", isOn: $includePage)
                if mode != .feynman {
                    GoodnotesCardDivider()
                    CompanionStepperRow(title: "Anzahl: \(count)", value: $count, range: 3...20)
                }
                GoodnotesCardDivider()
                GoodnotesMenuPickerRow(title: "Sprache", selectionLabel: languageTitle) {
                    Picker("Sprache", selection: $language) { Text("Wie Material").tag("auto"); Text("Deutsch").tag("de"); Text("English").tag("en") }
                }
                GoodnotesCardDivider()
                GoodnotesTextFieldRow(title: "Fach", placeholder: "für Obsidian", text: $subject)
            }
        }
    }

    private var languageTitle: String { language == "de" ? "Deutsch" : language == "en" ? "English" : "Wie Material" }

    // Flashcards
    private func flashcardSection(_ deck: SprintDeck) -> some View {
        GoodnotesModalSection(header: "Karte \(min(deck.progress.done + 1, deck.progress.total)) von \(deck.progress.total)") {
            VStack(spacing: CompanionStyle.l) {
                if let card = deck.current {
                    ZStack {
                        RoundedRectangle(cornerRadius: CompanionStyle.controlRadius, style: .continuous)
                            .fill(deck.flipped ? CompanionStyle.ok.opacity(0.16) : CompanionStyle.accent.opacity(0.16))
                        Text(deck.flipped ? card.a : card.q).font(.title3.weight(.semibold)).foregroundStyle(.white)
                            .multilineTextAlignment(.center).padding(CompanionStyle.xl)
                            .rotation3DEffect(.degrees(deck.flipped && !reduceMotion ? 180 : 0), axis: (x: 0, y: 1, z: 0))
                    }
                    .frame(minHeight: 200)
                    .rotation3DEffect(.degrees(deck.flipped && !reduceMotion ? 180 : 0), axis: (x: 0, y: 1, z: 0))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: deck.flipped)
                    .contentShape(Rectangle())
                    .onTapGesture { self.deck?.flipped.toggle() }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(deck.flipped ? "Antwort" : "Frage")
                    .accessibilityValue(deck.flipped ? card.a : card.q)
                    .accessibilityAddTraits(.isButton).accessibilityHint("Tippen zum Umdrehen")
                    .accessibilityAction { self.deck?.flipped.toggle() }
                    HStack(spacing: CompanionStyle.m) {
                        Button { do { try controller.recordPractice(card, known: false) } catch let failure { error = failure.localizedDescription }; self.deck?.mark(.review) } label: { Label("Nochmal", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity) }
                            .buttonStyle(.bordered).tint(CompanionStyle.warn)
                        Button { do { try controller.recordPractice(card, known: true) } catch let failure { error = failure.localizedDescription }; self.deck?.mark(.known) } label: { Label("Gewusst", systemImage: "checkmark").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).tint(CompanionStyle.ok)
                    }
                    .controlSize(.large).buttonBorderShape(.capsule)
                } else {
                    Text("Runde fertig: \(deck.known) gewusst, \(deck.toReview.count) zum Wiederholen.").font(.headline).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !deck.toReview.isEmpty {
                        Button("Nur die Wiederholungskarten nochmal") { self.deck?.restartWithReview() }
                            .buttonStyle(.bordered).buttonBorderShape(.capsule)
                    }
                }
            }
            .padding(CompanionStyle.l)
        }
    }

    // Operatoren
    private var operatorSection: some View {
        GoodnotesModalSection(header: "Prüfungsfragen") {
            ForEach(Array(questions.enumerated()), id: \.element.id) { index, q in
                if index > 0 { GoodnotesCardDivider() }
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(q.op) \(q.question)").font(.body.weight(.semibold)).foregroundStyle(.white)
                    Text("AFB \(q.afb) · \(q.points) P.").font(.footnote).foregroundStyle(CompanionStyle.secondary)
                    if revealed.contains(q.id) {
                        ForEach(q.expectations, id: \.self) { Text("• \($0)").font(.callout).foregroundStyle(.white) }
                    } else {
                        Button("Erwartungshorizont aufdecken") { revealed.insert(q.id) }.font(.callout).foregroundStyle(CompanionStyle.action)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.vertical, 14)
            }
        }
    }

    // Feynman
    private var feynmanSection: some View {
        GoodnotesModalSection(header: "Erklär es in eigenen Worten") {
            GoodnotesTextFieldRow(title: "Begriff", placeholder: "z. B. Osmose", text: $concept)
            GoodnotesCardDivider()
            TextEditor(text: $explanation).scrollContentBackground(.hidden).foregroundStyle(.white)
                .frame(minHeight: 140).padding(.horizontal, 14).padding(.vertical, 8)
                .overlay(alignment: .topLeading) {
                    if explanation.isEmpty { Text("Tippen oder diktieren …").foregroundStyle(CompanionStyle.secondary).padding(.horizontal, 19).padding(.vertical, 16).allowsHitTesting(false) }
                }
            if !controller.transcript.isEmpty {
                GoodnotesCardDivider()
                GoodnotesActionRow(title: "Letzte Mitschrift übernehmen") { explanation = controller.transcript }
            }
            GoodnotesCardDivider()
            GoodnotesActionRow(title: loading ? "Prüfe …" : "Erklärung prüfen", isLoading: loading,
                               disabled: loading || explanation.trimmingCharacters(in: .whitespacesAndNewlines).count < 15) { Task { await grade() } }
            if let r = feynman {
                GoodnotesCardDivider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Score: \(r.score)/100").font(.headline).foregroundStyle(r.score >= 70 ? CompanionStyle.ok : (r.score >= 40 ? CompanionStyle.warn : CompanionStyle.bad))
                    if !r.missing.isEmpty { Text("Fehlende Verknüpfungen").font(.subheadline.weight(.semibold)); ForEach(r.missing, id: \.self) { Text("• \($0)") } }
                    if !r.misconceptions.isEmpty { Text("Fehlvorstellungen").font(.subheadline.weight(.semibold)); ForEach(r.misconceptions, id: \.self) { Text("• \($0)") } }
                    Text("Korrektur").font(.subheadline.weight(.semibold)); Text(r.correction)
                }
                .foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.vertical, 14)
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
