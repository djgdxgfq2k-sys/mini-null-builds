import Vision

enum HandwritingRecognition {
    struct Fragment {
        let text: String
        let box: CGRect
    }

    static func configure(_ request: VNRecognizeTextRequest) {
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let chosen = ["Deutsch": "de-DE", "English": "en-US", "Français": "fr-FR", "Español": "es-ES"][UserDefaults.standard.string(forKey: "nullmini.language") ?? ""] ?? "de-DE"
        request.recognitionLanguages = [chosen] + ["de-DE", "en-US"].filter { $0 != chosen }
        if chosen == "de-DE" {
            request.customWords = ["Größe", "Flächeninhalt", "Lösung", "größer", "gleichmäßig", "außerdem", "Übung", "Maßstab", "Straße"]
        }
    }

    static func lines(_ fragments: [Fragment]) -> [String] {
        var rows: [[Fragment]] = []
        for fragment in fragments.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let anchor = rows.last?.first,
               abs(fragment.box.midY - anchor.box.midY) <= max(fragment.box.height, anchor.box.height) * 0.48 {
                rows[rows.count - 1].append(fragment)
            } else { rows.append([fragment]) }
        }
        return rows.map { row in
            var text = ""
            var previous: Fragment?
            for part in row.sorted(by: { $0.box.minX < $1.box.minX }) {
                let value = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty else { continue }
                if let previous, part.box.minX - previous.box.maxX > 0.07 * part.box.height,
                   !",.;:!?)]".contains(value.first!) { text += " " }
                text += value
                previous = part
            }
            return text.precomposedStringWithCanonicalMapping
        }.filter { !$0.isEmpty }
    }

    static func searchKey(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.lowercased()
            .replacingOccurrences(of: "ä", with: "ae").replacingOccurrences(of: "ö", with: "oe")
            .replacingOccurrences(of: "ü", with: "ue").replacingOccurrences(of: "ß", with: "ss")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
