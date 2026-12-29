import Foundation
import SQLite3

public struct PreparedImport: Sendable {
    public let backup: BackupInfo
    public let sources: [(variant: WhatsAppVariant, chats: [SourceChat], alreadyImported: Set<String>)]
    /// Installed on the phone, but its chats are not in the backup.
    public let withoutChats: [WhatsAppVariant]
}

public struct ImportResult: Equatable, Sendable {
    public let counts: ImportCounts
    public let summary: ReadSummary
}

/// Runs one import. The working copies exist from `prepare` until `run` ends, an error or `discard`.
public actor ImportService {
    private let store: ArchiveStore
    private let workFolder: URL
    private var databases: [ExtractedDatabases] = []

    public init(store: ArchiveStore, workFolder: URL) {
        self.store = store
        self.workFolder = workFolder
    }

    /// `password` is only used when the backup is encrypted, and not kept.
    public func prepare(_ backup: BackupInfo, password: String? = nil) async throws -> PreparedImport {
        discard()
        do {
            let extraction = try BackupExtractor.extract(from: backup, to: workFolder, password: password)
            databases = extraction.databases
            var sources: [(variant: WhatsAppVariant, chats: [SourceChat], alreadyImported: Set<String>)] = []
            for files in extraction.databases {
                let chats = try WhatsAppReader(files).chats()
                let imported = try await store.importedChats(deviceID: backup.deviceID, variant: files.variant)
                sources.append((files.variant, chats, imported))
            }
            return PreparedImport(backup: backup, sources: sources, withoutChats: extraction.withoutChats)
        } catch {
            discard()
            throw error
        }
    }

    /// `progress` gets the number of messages done and the total.
    public func run(
        _ prepared: PreparedImport,
        chosen: [WhatsAppVariant: Set<String>],
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> ImportResult {
        defer { discard() }
        let files = Dictionary(uniqueKeysWithValues: databases.map { ($0.variant, $0) })
        let sources = prepared.sources.compactMap { source -> ImportSource? in
            let chats = source.chats.filter { chosen[source.variant]?.contains($0.jid) == true }
            return chats.isEmpty ? nil : ImportSource(
                variant: source.variant, chats: chats, files: files[source.variant]?.files)
        }
        let total = sources.flatMap(\.chats).map(\.messageCount).reduce(0, +)

        let (counts, summary) = try await store.importMessages(from: prepared.backup, sources: sources) {
            source, deliver in
            guard let files = files[source.variant] else { throw ImportError.unreadable(code: SQLITE_MISUSE) }
            let alreadyDone = sources.prefix { $0.variant != source.variant }
                .flatMap(\.chats).map(\.messageCount).reduce(0, +)
            var done = alreadyDone
            progress(done, total)
            return try WhatsAppReader(files).messages(in: Set(source.chats.map(\.jid))) { message in
                if done.isMultiple(of: 1_000) {
                    progress(min(done, total), total) // Calls without a message are not in the total.
                    try Task.checkCancellation()
                }
                try deliver(message)
                done += 1
            }
        }
        return ImportResult(counts: counts, summary: summary)
    }

    public func discard() {
        databases = []
        Self.sweep(workFolder)
    }

    /// Removes working copies, also those of a run that crashed.
    public static func sweep(_ workFolder: URL) {
        try? FileManager.default.removeItem(at: workFolder)
    }
}
