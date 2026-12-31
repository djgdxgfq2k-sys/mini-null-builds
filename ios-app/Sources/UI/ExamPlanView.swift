import SwiftUI

struct ExamPlanView: View {
    @State var plan: ExamPlan
    let sources: [StudyPage]
    let reviews: [PracticeReview]
    let save: (ExamPlan) -> Void
    let open: (StudyPage) -> Void

    var body: some View {
        let topics = plan.topics(sources, reviews: reviews)
        Section("Klausurstoff") {
            Text("Stoffplan mit Kommas trennen. Wiederholungen und offene Fehler helfen bei der Lernplanung. Sie sagen keine Prüfungsfragen voraus.").font(.caption)
            TextField("Themen", text: $plan.syllabus, axis: .vertical)
            Button("Stoffplan speichern") { save(plan) }
            Text("\(topics.filter { plan.covered.contains($0.id) }.count) von \(topics.count) Themen bearbeitet")
            if sources.isEmpty { Text("Für Belege die Bibliothek lesen. Nur Seiten dieses Notizbuchs zählen.").font(.caption) }
        }
        ForEach(topics) { topic in
            Section(topic.term) {
                Text(topic.support).font(.caption)
                Text("\(topic.evidence.count) Quellseiten · \(topic.outstanding) offene Korrekturen")
                Picker("Priorität", selection: Binding(get: { topic.priority }, set: {
                    plan.priorities[topic.id] = $0
                    save(plan)
                })) {
                    Text("Niedrig").tag(1)
                    Text("Mittel").tag(2)
                    Text("Hoch").tag(3)
                }
                Toggle("Bearbeitet", isOn: Binding(get: { plan.covered.contains(topic.id) }, set: { value in
                    if value { plan.covered.insert(topic.id) } else { plan.covered.remove(topic.id) }
                    save(plan)
                }))
                if !topic.evidence.isEmpty {
                    DisclosureGroup("Belege") {
                        ForEach(topic.evidence) { page in Button(page.label) { open(page) } }
                    }
                }
            }
        }
    }
}
