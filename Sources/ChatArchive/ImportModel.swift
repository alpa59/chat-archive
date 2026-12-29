import ArchiveCore
import SwiftUI

/// Connects the guide's steps to the phone, the backup folder and the archive.
@MainActor @Observable
final class ImportModel {
    struct ChatKey: Hashable {
        let variant: WhatsAppVariant
        let jid: String
    }

    var steps = ImportSteps()
    var chosen: Set<ChatKey> = []
    private(set) var backups: [BackupInfo] = []
    private(set) var hasFolder = false
    private(set) var prepared: PreparedImport?
    private(set) var result: ImportResult?
    private(set) var isPreparing = false
    /// Messages done and the total, while an import runs.
    private(set) var progress: (done: Int, total: Int)?

    @ObservationIgnored private let access: BackupFolderAccess
    @ObservationIgnored private let service: ImportService
    @ObservationIgnored private var importing: Task<Void, Never>?
    @ObservationIgnored private var watcher: PhoneWatcher?

    init(service: ImportService, access: BackupFolderAccess, watchesUSB: Bool = true) {
        self.service = service
        self.access = access
        guard watchesUSB else { return }
        watcher = PhoneWatcher { [weak self] phone in self?.steps.phoneChanged(phone) }
        watcher?.start()
    }

    /// Known once a backup of the connected phone has been seen.
    var phoneName: String {
        if let backup = steps.chosenBackup { return backup.deviceName }
        guard let phone = steps.phone else { return "iPhone" }
        return backups.first { $0.matches(usbSerial: phone.usbSerial) }?.deviceName ?? "iPhone"
    }

    // MARK: - Backups

    func chooseFolder() async {
        guard access.requestAccess() != nil else { return }
        await lookForBackups()
    }

    func lookForBackups() async {
        let found = try? await access.withAccess { try BackupLocator.backups(in: $0) }
        hasFolder = found != nil
        backups = found ?? []
        steps.backupsChanged(backups)
    }

    /// Copies the databases and lists the chats. Earlier choices are ticked, nothing on a first import.
    func prepare(password: String? = nil) async {
        guard let backup = steps.chosenBackup, prepared == nil, !isPreparing else { return }
        isPreparing = true
        defer { isPreparing = false }
        do {
            let service = service
            guard let prepared = try await access.withAccess({ _ in try await service.prepare(backup, password: password) }) else {
                throw ImportError.unreadable(code: 0)
            }
            self.prepared = prepared
            if chosen.isEmpty {
                chosen = Set(prepared.sources.flatMap { source in
                    source.alreadyImported.map { ChatKey(variant: source.variant, jid: $0) }
                })
            }
        } catch {
            failed(error)
        }
    }

    // MARK: - Import

    func startImport() {
        guard let prepared, importing == nil else { return }
        var chats: [WhatsAppVariant: Set<String>] = [:]
        for key in chosen { chats[key.variant, default: []].insert(key.jid) }
        progress = (0, 0)
        importing = Task {
            do {
                result = try await service.run(prepared, chosen: chats) { done, total in
                    Task { @MainActor in
                        if self.progress != nil { self.progress = (done, total) }
                    }
                }
                steps.imported()
            } catch {
                failed(error)
            }
            // The working copies are gone, so another try reads the backup again.
            self.prepared = nil
            progress = nil
            importing = nil
        }
    }

    func cancelImport() { importing?.cancel() }

    func tryAgain() {
        guard let backup = steps.chosenBackup else { return }
        steps.useExisting(backup)
    }

    func startOver() {
        prepared = nil
        result = nil
        chosen = []
        steps.startOver()
        Task { await service.discard() }
    }

    func copyReport() {
        guard let problem = steps.problem else { return }
        let backup = steps.chosenBackup ?? backups.first
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(
            DiagnosticReport(error: problem, iosVersion: backup?.iosVersion, summary: result?.summary).text,
            forType: .string)
    }

    private func failed(_ error: Error) {
        prepared = nil
        if error is CancellationError { return }
        steps.failed(error as? ImportError ?? .unreadable(code: 0))
    }
}
