import SwiftUI

struct PracticeView: View {
    let entries: [PracticeReview]
    let pageID: String
    let save: ([PracticeReview]) -> Void
    @State private var draft: PracticeReview?
    @State private var round = 0

    var body: some View {
        Section("Wiederholte Fehler im Notizbuch") {
            let exercises = PracticeReview.exercises(entries, round: round)
            if exercises.isEmpty {
                Text("Erfasse zwei offene Korrekturen zum selben Thema. Karten mit „Nochmal“ erscheinen ebenfalls hier.").font(.caption)
            } else {
                ForEach(exercises) { exercise in
                    VStack(alignment: .leading) {
                        Text("\(exercise.topic) · \(exercise.frequency) offen").font(.headline)
                        Text(exercise.prompt)
                        DisclosureGroup("Lösungsweg") { Text(exercise.solution) }.id("\(round)-\(exercise.topic)")
                    }
                }
                Button("Weitere Übung") { round += 1 }
            }
        }
        Section("Korrekturen") {
            Button("Fehler eintragen") {
                draft = PracticeReview(pageID: pageID, topic: "", question: "", correction: "")
            }.sheet(item: $draft) { item in
                CorrectionForm(entry: item) { updated in
                    var next = entries.filter { $0.id != item.id }
                    if let updated { next.append(updated) }
                    save(next)
                }
            }
            ForEach(entries) { entry in
                Button { draft = entry } label: {
                    VStack(alignment: .leading) {
                        Text(entry.topic).font(.headline)
                        Text(entry.question).strikethrough(entry.resolved)
                    }
                }
            }
        }
    }
}

private struct CorrectionForm: View {
    @State var entry: PracticeReview
    let save: (PracticeReview?) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                TextField("Thema, z. B. Vorzeichen, Brüche oder Klammern", text: $entry.topic)
                TextField("Aufgabe oder Fehler", text: $entry.question, axis: .vertical)
                TextField("Korrektur und Lösungsweg", text: $entry.correction, axis: .vertical)
                Toggle("Beherrscht", isOn: $entry.resolved)
                Button("Entfernen", role: .destructive) { save(nil); dismiss() }
            }
            .navigationTitle("Korrektur prüfen")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") { save(entry); dismiss() }
                        .disabled([entry.topic, entry.question, entry.correction].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                }
            }
        }
    }
}
