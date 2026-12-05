import Combine
import PencilKit
import SwiftUI
import UIKit

/// Voice or typed request -> gateway on the server (over Tailscale) -> answer streamed back and written
/// onto the page as ink below the last line, word by word. One undo removes the whole answer.
@MainActor final class NoteAgentController: ObservableObject {
    enum Phase: Equatable { case idle, loadingModel, listening, transcribing, waiting, writing }

    struct Turn: Identifiable, Equatable {
        let id: UUID
        let prompt: String
        var answer: String
        var route: String
    }

    @Published private(set) var phase: Phase = .idle
    @Published var typed = ""
    @Published private(set) var transcript = ""
    @Published private(set) var answer = ""
    @Published private(set) var route = ""
    @Published private(set) var message = ""
    @Published private(set) var level: Float = 0
    @Published private(set) var history: [Turn] = []
    @Published var attachPage = false
    @Published var useTrainedHandwriting = true

    let socket = TailscaleAgentSocket()
    private let whisper = M3WhisperTranscriber()
    private var job: Task<Void, Never>?
    private var socketChanges: AnyCancellable?

    init() {
        // The view observes this controller only; pass the socket's state changes through.
        socketChanges = socket.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var busy: Bool { phase != .idle }

    func talk(commands: CanvasCommands, page: NotebookPage, directory: URL, pageText: String) {
        guard !busy else { return }
        message = ""
        job = Task {
            do {
                let text = try await whisper.listenOnce(
                    onPhase: { phase in Task { @MainActor [weak self] in self?.phase = Self.map(phase) } },
                    onLevel: { level in Task { @MainActor [weak self] in self?.level = level } })
                level = 0
                guard !Task.isCancelled else { phase = .idle; return }
                guard !text.isEmpty else { message = "Nichts verstanden. Sprich nach dem Tippen auf das Mikrofon."; phase = .idle; return }
                transcript = text
                await ask(text, commands: commands, page: page, directory: directory, pageText: pageText)
            } catch {
                message = error.localizedDescription; phase = .idle; level = 0
            }
        }
    }

    func send(commands: CanvasCommands, page: NotebookPage, directory: URL, pageText: String) {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !text.isEmpty else { return }
        transcript = text; typed = ""; message = ""
        job = Task { await ask(text, commands: commands, page: page, directory: directory, pageText: pageText) }
    }

    /// Ends listening early (the recording so far is transcribed and sent).
    func stopListening() { Task { await whisper.stop() } }

    func cancel() {
        job?.cancel(); job = nil
        Task { await whisper.stop() }
        phase = .idle; level = 0
    }

    func clearHistory() {
        history.removeAll()
        transcript = ""
        answer = ""
        route = ""
        message = ""
    }

    private static func map(_ phase: M3WhisperTranscriber.Phase) -> Phase {
        switch phase { case .loadingModel: return .loadingModel; case .listening: return .listening; case .transcribing: return .transcribing }
    }

    private func ask(_ text: String, commands: CanvasCommands, page: NotebookPage, directory: URL, pageText: String) async {
        commands.flush()
        let drawing = commands.snapshot()
        let size = page.size
        let style = SynthInkStyle.matching(drawing)
        let anchor = PKStrokeSynthesizer.anchor(below: drawing, pageSize: size, style: style)
        let profile = useTrainedHandwriting ? HandwritingLibrary(directory: directory).profile : nil
        let writer = PKStrokeSynthesizer(anchor: anchor, pageSize: size, style: style, profile: profile)
        let request = AgentRequest(transcript: text,
                                   canvasImageBase64: attachPage ? Self.pageImage(drawing, size: size) : nil,
                                   cursor: anchor, pageText: String(pageText.prefix(8000)))
        let turnID = UUID()
        history.append(Turn(id: turnID, prompt: text, answer: "", route: ""))
        phase = .waiting; answer = ""; route = ""
        var firstInk = true
        func put(_ strokes: [PKStroke]) {
            guard !strokes.isEmpty else { return }
            commands.appendStreaming(strokes, startsUndoGroup: firstInk); firstInk = false
        }
        do {
            for try await event in socket.send(request) {
                switch event {
                case .status(let status): message = status
                case .route(let r, let backend, _, let ms):
                    route = "\(r) · \(backend)" + (ms > 0 ? " · Triage \(ms) ms" : ""); phase = .writing; message = ""
                    if let idx = history.firstIndex(where: { $0.id == turnID }) { history[idx].route = route }
                case .token(let token):
                    answer += token
                    if let idx = history.firstIndex(where: { $0.id == turnID }) { history[idx].answer = answer }
                    put(writer.write(token))
                case .done: put(writer.finish())
                case .failed(let failure): message = failure
                }
            }
            if writer.overflowed { message = "Die Seite ist voll. Der Rest der Antwort steht nur hier im Panel." }
        } catch is CancellationError {
            put(writer.finish())
        } catch {
            put(writer.finish()); message = error.localizedDescription
        }
        phase = .idle
    }

    /// The page's ink on white as a JPEG data URL (PDF backgrounds are not included).
    static func pageImage(_ drawing: PKDrawing, size: CGSize) -> String? {
        let rect = CGRect(origin: .zero, size: size)
        let renderer = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1.5; return f }())
        let image = renderer.image { context in
            UIColor.white.setFill(); context.fill(rect)
            drawing.image(from: rect, scale: 1.5).draw(in: rect)
        }
        return image.jpegData(compressionQuality: 0.7).map { "data:image/jpeg;base64," + $0.base64EncodedString() }
    }
}

@MainActor struct NoteAgentSection: View {
    let commands: CanvasCommands
    let page: NotebookPage
    let directory: URL
    let pageText: String
    var onClose: (() -> Void)? = nil
    var onToggleDock: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @StateObject private var agent = NoteAgentController()
    @State private var dockedLeading = true

    private enum Palette {
        static let drawer = Color(hex: "#1C1C1E")
        static let border = Color(hex: "#323235")
        static let composer = Color(hex: "#121214")
        static let composerBorder = Color(hex: "#2E2E32")
        static let pill = Color(hex: "#1C1C1E")
        static let pillBorder = Color(hex: "#3A3A3D")
        static let controlFill = Color(hex: "#2C2C2E")
        static let sparkleFill = Color(hex: "#1A2B45")
        static let sparkleBorder = Color(hex: "#243B5E")
        static let accentBlue = Color(hex: "#3DA6FF")
        static let secondary = Color(hex: "#8E8E93")
        static let label = Color(hex: "#E5E5EA")
        static let subtleIcon = Color(hex: "#C7C7CC")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            Rectangle()
                .fill(Palette.border)
                .frame(height: 0.5)

            VStack(alignment: .leading, spacing: 12) {
                if shouldShowStatusBanner {
                    statusBanner
                }

                if hasConversation {
                    conversationFeed
                }

                composerCard

                Text("KI-generierte Inhalte können unzuverlässig sein")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
        }
        .background(Palette.drawer)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Palette.border)
                .frame(width: 0.5)
        }
        .onAppear { agent.socket.connect() }
        .onDisappear { agent.cancel(); agent.socket.disconnect() }
    }

    // MARK: - Top Header Bar

    private var headerBar: some View {
        HStack(spacing: 12) {
            Menu {
                Section("Verbindung: \(connectionText)") {
                    Toggle("Seite als Bild mitsenden", isOn: $agent.attachPage)
                    Toggle("In meiner trainierten Handschrift schreiben", isOn: $agent.useTrainedHandwriting)
                }
                if agent.busy {
                    Button("Abbrechen", role: .cancel) { agent.cancel() }
                }
                Button("Verlauf leeren", role: .destructive) { agent.clearHistory() }
                    .disabled(!hasConversation && agent.message.isEmpty)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.subtleIcon)
                    .frame(width: 28, height: 28)
                    .overlay {
                        Circle().stroke(Palette.secondary.opacity(0.8), lineWidth: 1.2)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Optionen")

            Button {
                if let onToggleDock { onToggleDock() }
                else { dockedLeading.toggle() }
            } label: {
                Image(systemName: dockedLeading ? "sidebar.left" : "sidebar.right")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Palette.subtleIcon)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Seitenleiste andocken")

            Spacer(minLength: 0)

            Button {
                if let onClose { onClose() }
                else { dismiss() }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.subtleIcon)
                    .frame(width: 32, height: 32)
                    .background(Palette.controlFill, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Schließen")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - Status Banner

    private var statusBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if agent.busy {
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Palette.accentBlue)
                } else {
                    Circle()
                        .fill(connectionColor)
                        .frame(width: 7, height: 7)
                }

                Text(statusBannerText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(agent.message.isEmpty ? Palette.label : Color.orange)
                    .lineLimit(2)

                Spacer(minLength: 4)

                if agent.busy {
                    Button("Abbrechen") { agent.cancel() }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.accentBlue)
                        .buttonStyle(.plain)
                } else {
                    Text(connectionText)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondary)
                }
            }

            if agent.phase == .listening {
                GeometryReader { geo in
                    Capsule()
                        .fill(Palette.accentBlue)
                        .frame(width: max(4, geo.size.width * CGFloat(agent.level)))
                }
                .frame(height: 4)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Palette.composer, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Palette.composerBorder, lineWidth: 1)
        }
    }

    // MARK: - Conversation Feed

    private var conversationFeed: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(agent.history) { turn in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Spacer(minLength: 24)
                                Text(turn.prompt)
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(Palette.controlFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }

                            if !turn.answer.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(turn.answer)
                                        .font(.system(size: 13.5))
                                        .foregroundStyle(Palette.label)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)

                                    if !turn.route.isEmpty {
                                        Text(turn.route)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(Palette.secondary)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(Palette.composer, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(Palette.composerBorder, lineWidth: 0.75)
                                }
                            }
                        }
                        .id(turn.id)
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(maxHeight: 240)
            .onChange(of: agent.answer) { _, _ in
                if let lastID = agent.history.last?.id {
                    proxy.scrollTo(lastID, anchor: .bottom)
                }
            }
        }
    }

    // MARK: - Prompt Composer Card

    private var composerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: .topLeading) {
                if agent.typed.isEmpty {
                    Text("Beginne mit einer Idee …")
                        .font(.system(size: 15))
                        .foregroundStyle(Palette.secondary)
                        .padding(.top, 2)
                        .allowsHitTesting(false)
                }
                TextField("", text: $agent.typed, axis: .vertical)
                    .font(.system(size: 15))
                    .foregroundStyle(.white)
                    .tint(Palette.accentBlue)
                    .lineLimit(2 ... 6)
                    .onSubmit { sendPrompt() }
            }
            .frame(minHeight: 44, alignment: .topLeading)

            HStack(spacing: 8) {
                Button { agent.attachPage.toggle() } label: {
                    Image(systemName: "sparkle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.accentBlue)
                        .frame(width: 30, height: 30)
                        .background(Palette.sparkleFill, in: Circle())
                        .overlay {
                            Circle().stroke(
                                agent.attachPage ? Palette.accentBlue : Palette.sparkleBorder,
                                lineWidth: agent.attachPage ? 1.5 : 1
                            )
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Seite als Bild mitsenden")

                Button { agent.useTrainedHandwriting.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "pencil.and.scribble")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Palette.subtleIcon)
                        Text("Erstellen")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Palette.label)
                        Image(systemName: agent.useTrainedHandwriting ? "checkmark" : "pencil")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(agent.useTrainedHandwriting ? Palette.accentBlue : Palette.secondary)
                            .frame(width: 18, height: 18)
                            .background(
                                agent.useTrainedHandwriting ? Palette.sparkleFill : Palette.controlFill,
                                in: Circle()
                            )
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 6)
                    .frame(height: 30)
                    .background(Palette.pill, in: Capsule())
                    .overlay {
                        Capsule().stroke(Palette.pillBorder, lineWidth: 1)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("In meiner trainierten Handschrift schreiben")

                Button { micTapped() } label: {
                    Image(systemName: agent.phase == .listening ? "stop.fill" : "mic.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(agent.phase == .listening ? .white : Palette.subtleIcon)
                        .frame(width: 30, height: 30)
                        .background(
                            agent.phase == .listening ? Color.red : Palette.pill,
                            in: Circle()
                        )
                        .overlay {
                            Circle().stroke(
                                agent.phase == .listening ? Color.red : Palette.pillBorder,
                                lineWidth: 1
                            )
                        }
                }
                .buttonStyle(.plain)
                .disabled(agent.busy && agent.phase != .listening)
                .accessibilityLabel(agent.phase == .listening ? "Aufnahme beenden" : "Frage sprechen")

                Spacer(minLength: 4)

                Button { sendPrompt() } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(canSend ? .white : Palette.secondary)
                        .frame(width: 30, height: 30)
                        .background(
                            hasTypedText ? Palette.accentBlue : Palette.controlFill,
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel("Senden")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .background(Palette.composer, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Palette.composerBorder, lineWidth: 1)
        }
    }

    // MARK: - Actions & Derived State

    private var hasTypedText: Bool {
        !agent.typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSend: Bool {
        !agent.busy && hasTypedText
    }

    private var hasConversation: Bool {
        !agent.history.isEmpty
    }

    private var shouldShowStatusBanner: Bool {
        agent.busy || !agent.message.isEmpty || agent.socket.state != .connected
    }

    private var statusBannerText: String {
        if !agent.message.isEmpty { return agent.message }
        if agent.busy { return phaseText }
        return "Notiz-Agent"
    }

    private func sendPrompt() {
        agent.send(commands: commands, page: page, directory: directory, pageText: pageText)
    }

    private func micTapped() {
        if agent.phase == .listening { agent.stopListening() }
        else { agent.talk(commands: commands, page: page, directory: directory, pageText: pageText) }
    }

    private var phaseText: String {
        switch agent.phase {
        case .idle: return "Tippen und sprechen – die Antwort erscheint als Tinte unter deiner letzten Zeile."
        case .loadingModel: return "Vorbereitung läuft …"
        case .listening: return "Ich höre zu …"
        case .transcribing: return "Wird transkribiert …"
        case .waiting: return "Warte auf den Server …"
        case .writing: return "Schreibt auf die Seite …"
        }
    }

    private var connectionText: String {
        switch agent.socket.state {
        case .idle: return "getrennt"
        case .connecting: return "verbindet …"
        case .connected: return "verbunden"
        case .waiting(let s): return "neuer Versuch in \(s) s"
        case .failed(let m): return m
        }
    }

    private var connectionColor: Color {
        switch agent.socket.state {
        case .connected: return .green
        case .connecting, .waiting: return .orange
        case .failed: return .red
        case .idle: return .gray
        }
    }
}
