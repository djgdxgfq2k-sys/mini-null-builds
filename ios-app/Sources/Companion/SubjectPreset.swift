import SwiftUI

/// School subject the companion is working in. The server maps it to STT vocabulary boosting, formatting / ink
/// rules (aligned steps for Math/Physics, labelled bullets for Bio/Geo, margin notes for German/English/History)
/// and the output language (English lesson -> English, everything else -> German).
enum SubjectPreset: String, CaseIterable, Identifiable, Sendable {
    case general, math, physics, chemistry, biology, geography, german, english, history

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "Allgemein"
        case .math: "Mathe"
        case .physics: "Physik"
        case .chemistry: "Chemie"
        case .biology: "Biologie"
        case .geography: "Erdkunde"
        case .german: "Deutsch"
        case .english: "Englisch"
        case .history: "Geschichte"
        }
    }

    var symbol: String {
        switch self {
        case .general: "books.vertical"
        case .math: "function"
        case .physics: "atom"
        case .chemistry: "flask"
        case .biology: "leaf"
        case .geography: "globe.europe.africa"
        case .german: "text.book.closed"
        case .english: "character.bubble"
        case .history: "building.columns"
        }
    }

    /// Output language the server locks answers to (mirrors `subject_presets.py`).
    var language: String { self == .english ? "en" : "de" }

    /// Maps a library folder / timetable name ("Mathe", "Bio", "Englisch" …) to a preset.
    static func matching(_ name: String) -> SubjectPreset? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let aliases: [String: SubjectPreset] = [
            "mathe": .math, "mathematik": .math, "math": .math, "physik": .physics, "physics": .physics,
            "chemie": .chemistry, "chemistry": .chemistry, "bio": .biology, "biologie": .biology, "biology": .biology,
            "erdkunde": .geography, "geo": .geography, "geographie": .geography, "geography": .geography,
            "deutsch": .german, "german": .german, "englisch": .english, "english": .english,
            "geschichte": .history, "history": .history, "allgemein": .general, "general": .general,
        ]
        return aliases[key] ?? SubjectPreset(rawValue: key)
    }
}

/// Persisted study context (subject, notebook, cross-page "Notebook Memory" toggle). Read without actor hops so
/// the socket URL builder (`CompanionConfig.url`) and message builders can attach it as metadata.
enum StudyContextDefaults {
    static let subjectKey = "nullmini.companion.subject"
    static let memoryKey = "nullmini.companion.notebookMemory"
    static let notebookKey = "nullmini.companion.notebook"

    static func subject(_ defaults: UserDefaults = .standard) -> SubjectPreset {
        defaults.string(forKey: subjectKey).flatMap(SubjectPreset.init(rawValue:)) ?? .general
    }

    static func notebookMemory(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: memoryKey) as? Bool ?? true
    }

    static func notebook(_ defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: notebookKey) ?? ""
    }

    /// `subject`, `notebook_memory` (and `notebook` when set) for JSON messages (`solve_page`, `set_context` …).
    static func messageFields(_ defaults: UserDefaults = .standard) -> [String: Any] {
        var fields: [String: Any] = ["subject": subject(defaults).rawValue, "notebook_memory": notebookMemory(defaults)]
        let nb = notebook(defaults)
        if !nb.isEmpty { fields["notebook"] = nb }
        return fields
    }

    /// Same metadata as WebSocket query items, so a reconnect restores the context before the first frame.
    static func queryItems(_ defaults: UserDefaults = .standard) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "subject", value: subject(defaults).rawValue),
                     URLQueryItem(name: "notebook_memory", value: notebookMemory(defaults) ? "1" : "0")]
        let nb = notebook(defaults)
        if !nb.isEmpty { items.append(URLQueryItem(name: "notebook", value: nb)) }
        return items
    }
}

extension CompanionController {
    /// Pushes the current subject / memory toggle to both live sockets (no-op while disconnected; the next connect
    /// carries it in the URL anyway).
    func applyStudyContext() {
        var message = StudyContextDefaults.messageFields()
        message["type"] = "set_context"
        audioSocket.sendJSON(message)
        inkSocket.sendJSON(message)
    }
}

/// Compact subject selector for the answer HUD: a menu with the subject list and the Notebook Memory switch.
@MainActor struct SubjectPresetPicker: View {
    @AppStorage(StudyContextDefaults.subjectKey) private var subjectRaw = SubjectPreset.general.rawValue
    @AppStorage(StudyContextDefaults.memoryKey) private var notebookMemory = true
    var onChange: () -> Void

    private var subject: SubjectPreset { SubjectPreset(rawValue: subjectRaw) ?? .general }

    var body: some View {
        Menu {
            Picker("Fach", selection: Binding(get: { subject }, set: { subjectRaw = $0.rawValue; onChange() })) {
                ForEach(SubjectPreset.allCases) { preset in
                    Label(preset.title, systemImage: preset.symbol).tag(preset)
                }
            }
            Divider()
            Toggle(isOn: Binding(get: { notebookMemory }, set: { notebookMemory = $0; onChange() })) {
                Label("Notebook Memory", systemImage: "brain.head.profile")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: subject.symbol)
                Text(subject.title).lineLimit(1)
                if notebookMemory { Image(systemName: "brain.head.profile").foregroundStyle(.green) }
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 8).frame(height: 26)
            .background(.white.opacity(0.10), in: Capsule())
        }
        .accessibilityLabel("Fach: \(subject.title)\(notebookMemory ? ", Notebook Memory an" : "")")
    }
}
