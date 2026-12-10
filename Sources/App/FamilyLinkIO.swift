import Foundation

/// Reads and writes the family file in the shared App Group container.
/// `containerURL` is nil when the build isn't signed with the App Group; FEAST then works on its own.
enum FamilyLinkIO {
    static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: FamilyLink.groupID)?
            .appendingPathComponent(FamilyLink.fileName)
    }

    static var isAvailable: Bool { fileURL != nil }

    static func read() -> FamilyFile? {
        guard let url = fileURL else { return nil }
        var out: FamilyFile?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: nil) { u in
            guard let data = try? Data(contentsOf: u) else { return }
            out = try? decoder.decode(FamilyFile.self, from: data)
        }
        return out
    }

    /// Rewrites our own entry, keeping the other apps' entries as they are on disk right now.
    static func write(_ entry: FamilyEntry) {
        guard let url = fileURL else { return }
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forMerging, error: nil) { u in
            let current = (try? Data(contentsOf: u)).flatMap { try? decoder.decode(FamilyFile.self, from: $0) }
            let next = FamilyLink.merged(current, with: entry)
            if let data = try? encoder.encode(next) { try? data.write(to: u, options: .atomic) }
        }
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
