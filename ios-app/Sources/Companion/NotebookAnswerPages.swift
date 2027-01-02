import Foundation

/// A solver's virtual page number may already be occupied in the editor. Only
/// a page appended for this job can receive its off-worksheet strokes.
struct NotebookAnswerPages {
    private struct Key: Hashable {
        let job: String
        let index: Int

        init?(_ frame: [String: Any]) {
            guard let job = frame["job_id"] as? String, !job.isEmpty,
                  let index = frame["page_index"] as? Int, index >= 0 else { return nil }
            self.job = job
            self.index = index
        }
    }

    private var ids: [Key: String] = [:]

    mutating func register(_ frame: [String: Any], append: (String) -> String?) -> Bool {
        guard let key = Key(frame), let paper = frame["paper"] as? String,
              paper == "grid" || paper == "lined" else { return false }
        if ids[key] != nil { return true }
        guard let id = append(paper == "grid" ? "grid5mm" : "lined") else { return false }
        ids[key] = id
        return true
    }

    func resolve(_ frame: [String: Any], pages: [NotebookPage], requestedID: String? = nil) -> [String: Any]? {
        let id: String
        if frame["notebook_page"] as? Bool == true {
            guard let key = Key(frame), let appended = ids[key] else { return nil }
            id = appended
        } else if let pinned = requestedID ?? (frame["target_page_id"] as? String) {
            id = pinned
        } else {
            guard let index = frame["page_index"] as? Int, pages.indices.contains(index) else { return nil }
            id = pages[index].id
        }
        guard let index = pages.firstIndex(where: { $0.id == id }) else { return nil }
        var local = frame
        local["page_index"] = index
        local["target_page_id"] = id
        return local
    }

    mutating func finish(_ job: String) {
        ids = ids.filter { $0.key.job != job }
    }
}
