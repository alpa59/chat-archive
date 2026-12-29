import Foundation

/// One app's files in a backup, by their path on the phone. The keys stay in memory until the import ends.
struct BackupFiles: Sendable {
    struct Entry {
        let url: URL
        /// Holds the key when the backup is encrypted.
        let record: Data
    }

    let entries: [String: Entry]
    let keys: BackupKeys?

    func copy(_ path: String, to destination: URL) throws {
        guard let entry = entries[path] else { throw CocoaError(.fileNoSuchFile) }
        if let keys, let key = try keys.fileKey(in: entry.record) {
            try Data().write(to: destination)
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            try BackupKeys.decrypt(entry.url, key: key) { try output.write(contentsOf: $0) }
        } else {
            try FileManager.default.copyItem(at: entry.url, to: destination)
        }
    }

    /// Nil when the backup does not have the file, or its key cannot be opened.
    func media(_ path: String) -> MediaFile? {
        guard let entry = entries[path] else { return nil }
        var key: Data?
        if let keys {
            guard let found = try? keys.fileKey(in: entry.record) else { return nil }
            key = found
        }
        // Only the ending comes from the phone, and only when it is a plain one.
        let ending = URL(filePath: path).pathExtension.lowercased()
        let isPlain = ending.count <= 10 && ending.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return MediaFile(
            location: entry.url.pathComponents.suffix(3).joined(separator: "/"), ending: isPlain ? ending : "", key: key)
    }
}

/// A photo or other file that stays in the iPhone backup. The archive only knows where it is and how to open it.
public struct MediaFile: Codable, Equatable, Sendable {
    /// From the folder that holds all backups.
    let location: String
    public let ending: String
    /// Opens this one file of an encrypted backup.
    let key: Data?

    /// Throws when the backup is gone, or was made again and the file changed.
    public func data(in backups: URL) throws -> Data {
        let source = backups.appending(path: location)
        guard let key else { return try Data(contentsOf: source) }
        var data = Data()
        try BackupKeys.decrypt(source, key: key) { data.append(contentsOf: $0) }
        return data
    }
}
