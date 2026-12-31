import Foundation
import CryptoKit

struct PageSyncInventory: Decodable, Sendable {
    let revision: String
    let files: [String: String]

    func writeChanges(_ item: LibraryItem, from directory: URL, to output: URL) throws {
        var entries = ["nullmini/manifest.json": try JSONEncoder().encode(ArchiveManifest(item: item))]
        var retained: [String] = []
        let filesOnDisk = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        for file in filesOnDisk where file.lastPathComponent != "library.json" {
            try Task.checkCancellation()
            let flags = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard flags.isRegularFile == true, flags.isSymbolicLink != true else {
                throw NotebookError.invalid("Ungültige Seitendatei.")
            }
            let name = "nullmini/files/" + file.lastPathComponent
            let data = try Data(contentsOf: file, options: .mappedIfSafe)
            if let expected = files[name], SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == expected {
                retained.append(name)
            } else {
                entries[name] = data
            }
        }
        entries["retain.json"] = try JSONEncoder().encode(retained.sorted())
        try NotebookArchive.write(entries, to: output)
    }
}
