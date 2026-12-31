import SwiftUI
import PencilKit
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: Page assistant and maths help

/// Reads the current page on the device (handwriting, typed text and PDF text) and answers questions
/// about it with Apple's on-device language model. Nothing leaves the iPad.
@MainActor final class PageAssistant: ObservableObject {
    @Published var question = ""
    @Published var answer = ""
    @Published var pageText = ""
    @Published var busy = false
    @Published var status = ""

    static var modelAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { if case .available = SystemLanguageModel.default.availability { return true } }
        #endif
        return false
    }

    /// Vision OCR with the user's language first; shared by the page assistant and the handwriting studio.
    nonisolated static func recognizeText(_ cg: CGImage) -> [String] {
        let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate; request.usesLanguageCorrection = true
        let chosen = ["Deutsch": "de-DE", "English": "en-US", "Français": "fr-FR", "Español": "es-ES"][UserDefaults.standard.string(forKey: "nullmini.language") ?? ""]
        request.recognitionLanguages = (chosen.map { [$0] } ?? []) + ["de-DE", "en-US"].filter { $0 != chosen }
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }

    func read(page: NotebookPage, directory: URL) async {
        status = "Seite wird gelesen …"
        let text = await Task.detached(priority: .userInitiated) { () -> String in
            var parts: [String] = []
            if let image = try? NotebookThumbnail.render(page: page, directory: directory, width: 1600), let cg = image.cgImage {
                parts += PageAssistant.recognizeText(cg)
            }
            return parts.joined(separator: "\n")
        }.value
        pageText = text
        status = text.isEmpty ? "Auf dieser Seite wurde kein Text erkannt." : "\(text.split(separator: "\n").count) Zeilen erkannt."
    }

    func ask(math: Bool) async {
        let prompt = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty || math else { return }
        busy = true; defer { busy = false }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), Self.modelAvailable {
            let instructions = math
                ? "Du bist eine Mathe-Assistenz für Schüler. Prüfe die Rechnungen auf der Seite Schritt für Schritt, nenne Fehler und die richtige Lösung. Antworte auf Deutsch und knapp."
                : "Du hilfst beim Lernen mit handschriftlichen Notizen. Antworte auf Deutsch, knapp und nur auf Grundlage der Seite, wenn die Frage sich darauf bezieht."
            let session = LanguageModelSession(instructions: instructions)
            do {
                let request = "Text der Seite (automatisch erkannt, kann Fehler enthalten):\n\(pageText.prefix(6000))\n\n" + (prompt.isEmpty ? "Prüfe die Mathematik auf dieser Seite." : "Frage: \(prompt)")
                answer = try await session.respond(to: request).content
            } catch { answer = "Die Antwort konnte nicht erzeugt werden: \(error.localizedDescription)" }
            return
        }
        #endif
        answer = "Apple Intelligence ist auf diesem iPad nicht verfügbar oder nicht eingeschaltet (Einstellungen → Apple Intelligence & Siri). Der erkannte Text der Seite steht oben und lässt sich kopieren."
    }
}

@MainActor struct AssistantPanel: View {
    let page: NotebookPage?
    let directory: URL
    var math = false
    var commands: CanvasCommands? = nil
    @StateObject private var assistant = PageAssistant()
    @AppStorage("nullmini.mathSuggestions") private var mathSuggestions = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !math, let page, let commands {
                NoteAgentSection(commands: commands, page: page, directory: directory, pageText: assistant.pageText)
            }
            HStack(spacing: 8) {
                Image(systemName: math ? "function" : "sparkles").foregroundStyle(Theme.accent)
                Text(math ? "Prüft Rechnungen auf dieser Seite." : "Fragen zu dieser Seite stellen.").font(.subheadline)
                Spacer()
                if assistant.busy { ProgressView() }
            }
            Text(assistant.status).font(.caption).foregroundStyle(Theme.secondary)
            if !assistant.pageText.isEmpty {
                ScrollView { Text(assistant.pageText).font(.reference(13)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                    .frame(maxHeight: 160).padding(10).background(Theme.sidebar, in: RoundedRectangle(cornerRadius: 10)).transition(.opacity)
            }
            if !math {
                HStack {
                    TextField("Frage eingeben", text: $assistant.question).textFieldStyle(.roundedBorder).onSubmit { Task { await assistant.ask(math: false) } }
                    Button("Fragen") { Task { await assistant.ask(math: false) } }.buttonStyle(.borderedProminent).disabled(assistant.busy || assistant.question.isEmpty)
                }
            } else {
                Button { Task { await assistant.ask(math: true) } } label: { Label("Seite prüfen", systemImage: "checkmark.seal") }.buttonStyle(.borderedProminent).disabled(assistant.busy)
            }
            ScrollView { Text(assistant.answer).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
            Spacer(minLength: 0)
        }.padding(20)
            .animation(LibraryMotion.animation(LibraryMotion.expand), value: assistant.pageText.isEmpty)
            .animation(LibraryMotion.animation(LibraryMotion.cross), value: assistant.busy)
            .task(id: page?.id) {
                guard let page else { return }
                await assistant.read(page: page, directory: directory)
                guard !Task.isCancelled, math, mathSuggestions, !assistant.busy,
                      !assistant.pageText.isEmpty, PageAssistant.modelAvailable else { return }
                await assistant.ask(math: true)
            }
    }
}

struct MathSuggestionSettings: View {
    var openMath: (() -> Void)?
    @AppStorage("nullmini.mathSuggestions") private var enabled = false

    var body: some View {
        VStack(spacing: 0) {
            Text("Mathe-Assistenz").font(.reference(17, .semibold)).frame(height: 64)
            VStack(spacing: 0) {
                ZStack(alignment: .leading) {
                    Canvas { context, size in
                        var grid = Path()
                        for x in stride(from: CGFloat.zero, through: size.width, by: 12) {
                            grid.move(to: CGPoint(x: x, y: 0))
                            grid.addLine(to: CGPoint(x: x, y: size.height))
                        }
                        for y in stride(from: CGFloat.zero, through: size.height, by: 12) {
                            grid.move(to: CGPoint(x: 0, y: y))
                            grid.addLine(to: CGPoint(x: size.width, y: y))
                        }
                        context.stroke(grid, with: .color(.gray.opacity(0.35)), lineWidth: 0.5)
                    }
                    .background(Color(hex: "#FFFDF1"))
                    VStack(alignment: .leading, spacing: 10) {
                        Text("(4x − 5) (2x + 8) = 0").foregroundStyle(.black)
                        if enabled { Text("x = 1,25  oder  x = −4").foregroundStyle(.blue).transition(.opacity) }
                    }.font(.system(size: 18, design: .serif)).italic().padding(.leading, 32)
                }.frame(height: 180).editorAnimation(EditorMotion.options, value: enabled)
                Toggle("Vorschläge", isOn: $enabled).toggleStyle(.reference).padding(.horizontal, 16).frame(height: 52)
            }.background(EditorColors.card).clipShape(RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius))
            Text("Beim Öffnen der Mathe-Assistenz wird die Seite automatisch mit Apple Intelligence geprüft, wenn es auf dem iPad verfügbar ist.")
                .font(.reference(13)).foregroundStyle(Theme.secondary).padding(12)
            if let openMath {
                Button("Mathe-Assistenz öffnen", action: openMath).foregroundStyle(Theme.activeBlue).frame(height: 44)
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 16)
        .background(EditorColors.popover)
    }
}

// MARK: Writing aids

struct WritingAidsView: View {
    @Binding var settings: ToolSettings
    var width: CGFloat = 340
    var titleHeight: CGFloat = 44
    var surface: Color = Theme.popover
    var body: some View {
        VStack(spacing: 0) {
            Text("Schreibhilfen").font(.reference(titleHeight > 44 ? 17 : 15, .semibold)).frame(height: titleHeight)
            Form {
                Section {
                    Toggle("Zeichnen und halten", isOn: $settings.drawAndHold).toggleStyle(.reference)
                    Toggle("Stärke nach Geschwindigkeit", isOn: $settings.reactToSpeed).toggleStyle(.reference)
                    Toggle("Textmarker gerade ziehen", isOn: $settings.straightHighlighter).toggleStyle(.reference)
                } footer: { Text("Halte den Stift am Ende eines Strichs kurz still, um eine saubere Form oder Linie zu erhalten.") }
                Section("Glättung") {
                    VStack(alignment: .leading) { Text("Stift").font(.caption); Slider(value: $settings.stabilization, in: 0 ... 1) }
                    VStack(alignment: .leading) { Text("Textmarker").font(.caption); Slider(value: $settings.highlighterStabilization, in: 0 ... 1) }
                }
                Section("Klebeband") {
                    HStack(spacing: 12) {
                        ForEach(["#E9B949", "#F28B82", "#81C995", "#8AB4F8", "#C58AF9", "#BDBBB5"], id: \.self) { color in
                            Button { settings.tapeColor = color } label: { Circle().fill(Color(hex: color)).frame(width: 26, height: 26).overlay { Circle().stroke(settings.tapeColor == color ? Theme.accent : .clear, lineWidth: 2).padding(-3) } }.buttonStyle(.solidPlain)
                        }
                    }
                }
            }.scrollContentBackground(.hidden)
        }.frame(width: width, height: 470).background(surface).paintsPopover(surface)
    }
}

// MARK: Timer

@MainActor final class StudyTimer: ObservableObject {
    @Published var remaining: TimeInterval = 25 * 60
    @Published var running = false
    @Published var visible = false
    private var end: Date?
    private var ticker: Timer?
    deinit { ticker?.invalidate() }
    func start(minutes: Double? = nil) {
        if let minutes { remaining = minutes * 60 }
        end = Date().addingTimeInterval(remaining); running = true; visible = true
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let end = self.end else { return }
                self.remaining = max(0, end.timeIntervalSinceNow)
                if self.remaining == 0 { self.pause(); UINotificationFeedbackGenerator().notificationOccurred(.success) }
            }
        }
    }
    func pause() { running = false; ticker?.invalidate(); ticker = nil }
    func close() { pause(); visible = false }
    var label: String { String(format: "%02d:%02d", Int(remaining) / 60, Int(remaining) % 60) }
}

struct StudyTimerPill: View {
    @ObservedObject var timer: StudyTimer
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "timer").foregroundStyle(timer.remaining == 0 ? .red : Theme.accent)
            Text(timer.label).font(.system(size: 17, weight: .semibold).monospacedDigit())
            Menu { ForEach([5.0, 10, 15, 25, 45, 60, 90], id: \.self) { m in Button("\(Int(m)) Minuten") { timer.start(minutes: m) } } } label: { Image(systemName: "clock.arrow.circlepath") }
            Button { timer.running ? timer.pause() : timer.start() } label: { Image(systemName: timer.running ? "pause.fill" : "play.fill").contentTransition(.symbolEffect(.replace)) }
            Button { timer.close() } label: { Image(systemName: "xmark") }
        }.foregroundStyle(.white).padding(.horizontal, 16).frame(height: 44).background(Theme.pill, in: Capsule()).overlay { Capsule().stroke(.white.opacity(0.1)) }
            .buttonStyle(.solidPlain).transition(.scale(scale: 0.8).combined(with: .opacity))
    }
}

// MARK: Flashcards

/// A study set is a notebook whose pages come in pairs: front, then back. Studying shows one card at a
/// time and flips it with a tap; swiping moves on.
@MainActor struct FlashcardStudyView: View {
    let item: LibraryItem
    let directory: URL
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var flipped = false
    private var cards: [(NotebookPage, NotebookPage?)] {
        stride(from: 0, to: item.pages.count, by: 2).map { (item.pages[$0], $0 + 1 < item.pages.count ? item.pages[$0 + 1] : nil) }
    }
    var body: some View {
        VStack(spacing: 22) {
            HStack {
                Button("Fertig") { dismiss() }
                Spacer(); Text(cards.isEmpty ? "Keine Karten" : "Karte \(index + 1) von \(cards.count)").font(.headline); Spacer()
                Button { flipped = false; index = 0 } label: { Image(systemName: "arrow.counterclockwise") }
            }.padding(.horizontal, 20).padding(.top, 16)
            if cards.indices.contains(index) {
                let card = cards[index]
                ZStack {
                    NotebookPreview(page: card.0, directory: directory).opacity(flipped ? 0 : 1)
                    if let back = card.1 { NotebookPreview(page: back, directory: directory).opacity(flipped ? 1 : 0).rotation3DEffect(.degrees(LibraryMotion.reducesMotion ? 0 : 180), axis: (0, 1, 0)) }
                }
                // Reduce Motion keeps the card still and only cross-fades the two sides.
                .rotation3DEffect(.degrees(flipped && !LibraryMotion.reducesMotion ? 180 : 0), axis: (0, 1, 0), perspective: 0.4)
                .padding(.horizontal, 40).frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(LibraryMotion.animation(.spring(response: 0.45, dampingFraction: 0.8))) { flipped.toggle() } }
                .gesture(DragGesture(minimumDistance: 40).onEnded { value in
                    let next = value.translation.width < 0 ? index + 1 : index - 1
                    guard cards.indices.contains(next) else { return }
                    withAnimation(LibraryMotion.animation(.easeInOut(duration: 0.25))) { flipped = false; index = next }
                })
                Text(flipped ? "Rückseite – wischen für die nächste Karte" : "Vorderseite – tippen zum Umdrehen").font(.footnote).foregroundStyle(Theme.secondary).padding(.bottom, 24)
            } else { Spacer() }
        }.foregroundStyle(.white).background(Theme.library.ignoresSafeArea())
    }
}

enum StudyDocuments {
    /// Front/back pairs with a label on each page, in landscape A5 like index cards.
    @MainActor static func createFlashcards(store: LibraryStore, parent: String?) -> LibraryItem? {
        guard var item = store.add(title: "Lernset", parent: parent, color: "#FFFFFF") else { return nil }
        item.kind = .flashcards
        item.pages = (0 ..< 10).map { i in var p = NotebookPage(); p.width = 595; p.height = 420; p.paper = "blank"; return p }
        for (i, page) in item.pages.enumerated() {
            let label = TextBox(text: i % 2 == 0 ? "Vorderseite \(i / 2 + 1)" : "Rückseite \(i / 2 + 1)", x: 16, y: 10, width: 220, height: 30, fontSize: 12)
            try? JSONEncoder().encode([label]).write(to: store.directory(item.id).appendingPathComponent(page.id + ".texts.json"), options: .atomic)
        }
        if let cover = NotebookCover.make(color: "#2E4A7D") { try? cover.write(to: NotebookCover.url(store.directory(item.id)), options: .atomic) }
        store.update(item); return item
    }
    /// A typed document: one blank page holding a page-wide text box ready for the keyboard.
    @MainActor static func createTextDocument(store: LibraryStore, parent: String?) -> LibraryItem? {
        guard var item = store.add(title: "Unbenanntes Textdokument", parent: parent, color: "#FFFFFF") else { return nil }
        item.pages[0].paper = "blank"
        let box = TextBox(text: "", x: 48, y: 56, width: item.pages[0].width - 96, height: item.pages[0].height - 112, fontSize: 17)
        try? JSONEncoder().encode([box]).write(to: store.directory(item.id).appendingPathComponent(item.pages[0].id + ".texts.json"), options: .atomic)
        store.update(item); return item
    }
}
