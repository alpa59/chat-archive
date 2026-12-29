import Foundation

public enum ImportStep: Int, CaseIterable, Sendable {
    case connect, prepare, backUp, chooseChats, putBack
}

public struct ConnectedPhone: Equatable, Sendable {
    public let usbSerial: String

    public init(usbSerial: String) { self.usbSerial = usbSerial }
}

/// Where the owner is in the guide. No clock, timer or file access: everything comes in as arguments.
public struct ImportSteps: Equatable, Sendable {
    public private(set) var current = ImportStep.connect
    public private(set) var problem: ImportError?
    public private(set) var chosenBackup: BackupInfo?

    /// Kept when the phone is unplugged, so that only its own backup counts.
    public private(set) var phone: ConnectedPhone?
    public private(set) var isPhoneConnected = false
    private var preparedAt: Date?

    public init() {}

    public mutating func phoneChanged(_ phone: ConnectedPhone?) {
        isPhoneConnected = phone != nil
        guard let phone else { return }
        self.phone = phone
        if current == .connect { current = .prepare }
    }

    public mutating func continueWithoutPhone() {
        if current == .connect { current = .prepare }
    }

    public mutating func confirmPrepared(now: Date) {
        preparedAt = now
        problem = nil
        current = .backUp
    }

    public mutating func backupsChanged(_ backups: [BackupInfo]) {
        guard current == .backUp, let preparedAt else { return }
        let finished = backups
            .filter { backup in phone.map { backup.matches(usbSerial: $0.usbSerial) } ?? true }
            .filter { $0.finishedAt != nil }
        let newest = finished.max { $0.finishedAt! < $1.finishedAt! }

        guard let newest, newest.finishedAt! > preparedAt else {
            return
        }
        use(newest)
    }

    public mutating func useExisting(_ backup: BackupInfo) {
        use(backup)
    }

    public mutating func failed(_ error: ImportError) {
        problem = error
        switch error {
        case .chatsMissing:
            chosenBackup = nil
            current = .prepare
        case .backupEncrypted, .wrongPassword, .backupUnfinished, .whatsAppNotFound, .unfamiliarDatabase,
             .notEnoughSpace, .unreadable:
            break
        }
    }

    public mutating func imported() {
        problem = nil
        current = .putBack
    }

    public mutating func startOver() {
        let connected = isPhoneConnected ? phone : nil
        self = ImportSteps()
        phoneChanged(connected)
    }

    private mutating func use(_ backup: BackupInfo) {
        problem = nil
        chosenBackup = backup
        current = .chooseChats
    }
}
