import Foundation
import SQLite3

public struct ExtractedDatabases: Sendable {
    public let variant: WhatsAppVariant
    public let chats: URL
    public let contacts: URL?
    var calls: URL?
    /// Everything of this app in the backup itself, photos included.
    var files = BackupFiles(entries: [:], keys: nil)
}

public struct Extraction: Sendable {
    public let databases: [ExtractedDatabases]
    /// Installed on the phone, but its chats are not in the backup.
    public let withoutChats: [WhatsAppVariant]
}

/// Copies WhatsApp's databases out of a backup, decrypted when it is encrypted. The backup is only read, and SQLite only sees the copies.
public enum BackupExtractor {
    public static func extract(
        from backup: BackupInfo,
        to workFolder: URL,
        password: String? = nil,
        freeSpace: (URL) throws -> Int64 = availableBytes
    ) throws -> Extraction {
        guard backup.finishedAt != nil else { throw ImportError.backupUnfinished }
        if backup.isEncrypted, password == nil { throw ImportError.backupEncrypted }

        do {
            let keys = backup.isEncrypted ? try password.map { try BackupKeys(backup: backup.folder, password: $0) } : nil
            try FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)

            let manifestCopy = workFolder.appending(path: "Manifest.db")
            let manifestSource = backup.folder.appending(path: "Manifest.db")
            try checkSpace(for: [manifestSource], in: workFolder, freeSpace)
            if let keys {
                try keys.decryptManifest(manifestSource, to: manifestCopy)
            } else {
                try FileManager.default.copyItem(at: manifestSource, to: manifestCopy)
            }
            // Writable, because SQLite cannot open a WAL database read-only without its -shm file. This is our own copy.
            let manifest = try SQLiteDatabase(url: manifestCopy, readOnly: false)

            var copies: [(files: BackupFiles, path: String, to: URL)] = []
            var databases: [ExtractedDatabases] = []
            var withoutChats: [WhatsAppVariant] = []
            for variant in WhatsAppVariant.allCases {
                let files = BackupFiles(
                    entries: try entries(of: variant, in: manifest, backup: backup.folder), keys: keys)
                if files.entries.isEmpty { continue }
                guard files.entries["ChatStorage.sqlite"] != nil else {
                    withoutChats.append(variant)
                    continue
                }
                let folder = workFolder.appending(path: variant.rawValue, directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for name in ["ChatStorage.sqlite", "ContactsV2.sqlite", "CallHistory.sqlite"] {
                    for suffix in ["", "-wal", "-shm"] {
                        guard files.entries[name + suffix] != nil else { continue }
                        copies.append((files, name + suffix, folder.appending(path: name + suffix)))
                    }
                }
                databases.append(ExtractedDatabases(
                    variant: variant,
                    chats: folder.appending(path: "ChatStorage.sqlite"),
                    contacts: files.entries["ContactsV2.sqlite"].map { _ in
                        folder.appending(path: "ContactsV2.sqlite")
                    },
                    calls: files.entries["CallHistory.sqlite"].map { _ in
                        folder.appending(path: "CallHistory.sqlite")
                    },
                    files: files
                ))
            }
            guard !databases.isEmpty else {
                throw withoutChats.isEmpty ? ImportError.whatsAppNotFound : ImportError.chatsMissing
            }
            try checkSpace(for: copies.compactMap { $0.files.entries[$0.path]?.url }, in: workFolder, freeSpace)
            for copy in copies { try copy.files.copy(copy.path, to: copy.to) }
            return Extraction(databases: databases, withoutChats: withoutChats)
        } catch let error as ImportError {
            throw error
        } catch {
            // File errors carry paths, so only a code goes on.
            throw ImportError.unreadable(code: SQLITE_IOERR)
        }
    }

    public static func availableBytes(at folder: URL) throws -> Int64 {
        try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage ?? 0
    }

    /// Where each of the app's files is in the backup, by its path on the phone.
    private static func entries(
        of variant: WhatsAppVariant, in manifest: SQLiteDatabase, backup: URL
    ) throws -> [String: BackupFiles.Entry] {
        var files: [String: BackupFiles.Entry] = [:]
        try manifest.query(
            "SELECT fileID, relativePath, file FROM Files WHERE domain = ? AND flags = 1", [.text(variant.domain)]
        ) { row in
            // The ID becomes part of a path, so nothing but a hash is accepted.
            guard let id = row.text(0), id.count == 40, id.allSatisfy(\.isHexDigit), let path = row.text(1) else {
                throw ImportError.unreadable(code: SQLITE_CORRUPT)
            }
            files[path] = BackupFiles.Entry(
                url: backup.appending(path: "\(id.prefix(2))/\(id)"), record: row.data(2) ?? Data())
        }
        return files
    }

    private static func checkSpace(
        for files: [URL], in workFolder: URL, _ freeSpace: (URL) throws -> Int64
    ) throws {
        let needed = try files.reduce(Int64(0)) { sum, file in
            sum + Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        }
        guard try freeSpace(workFolder) >= needed else { throw ImportError.notEnoughSpace(neededBytes: needed) }
    }
}
