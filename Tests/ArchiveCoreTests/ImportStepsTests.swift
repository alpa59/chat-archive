import Foundation
import Testing
@testable import ArchiveCore

@Suite struct ImportStepsTests {
    private let phone = ConnectedPhone(usbSerial: "00008110000A1B2C3D4E5F60")
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func backup(
        _ secondsAfterStart: Double?, deviceID: String = "00008110-000A1B2C3D4E5F60", encrypted: Bool = false
    ) -> BackupInfo {
        BackupInfo(
            folder: URL(filePath: "/nowhere"), deviceID: deviceID, deviceName: "Test iPhone", iosVersion: "19.2",
            finishedAt: secondsAfterStart.map { start + $0 }, isEncrypted: encrypted)
    }

    private func waitingForBackup() -> ImportSteps {
        var steps = ImportSteps()
        steps.phoneChanged(phone)
        #expect(steps.current == .prepare)
        steps.confirmPrepared(now: start)
        #expect(steps.current == .backUp)
        return steps
    }

    @Test func oldBackupDoesNotCount() {
        var steps = waitingForBackup()
        steps.backupsChanged([backup(-60)])
        #expect(steps.current == .backUp)
        #expect(steps.chosenBackup == nil)
    }

    @Test func newBackupMovesOn() {
        var steps = waitingForBackup()
        steps.backupsChanged([backup(60)])
        #expect(steps.current == .chooseChats)
        #expect(steps.chosenBackup == backup(60))
    }

    @Test func runningBackupKeepsWaiting() {
        var steps = waitingForBackup()
        steps.backupsChanged([backup(nil)])
        #expect(steps.current == .backUp)
        #expect(steps.problem == nil)
    }

    @Test func otherPhonesBackupIsIgnored() {
        var steps = waitingForBackup()
        steps.backupsChanged([backup(60, deviceID: "OTHER")])
        #expect(steps.current == .backUp)
    }

    @Test func anyPhoneCountsWithoutDetection() {
        var steps = ImportSteps()
        steps.continueWithoutPhone()
        #expect(steps.current == .prepare)
        steps.confirmPrepared(now: start)
        steps.backupsChanged([backup(60, deviceID: "OTHER")])
        #expect(steps.current == .chooseChats)
    }

    @Test func unpluggingDuringBackupWaits() {
        var steps = waitingForBackup()
        steps.phoneChanged(nil)
        #expect(steps.current == .backUp)
        steps.backupsChanged([backup(60, deviceID: "OTHER")])
        #expect(steps.current == .backUp)
        steps.backupsChanged([backup(60)])
        #expect(steps.current == .chooseChats)
    }

    @Test func unpluggingAfterBackupIsFine() {
        var steps = waitingForBackup()
        steps.backupsChanged([backup(60)])
        steps.phoneChanged(nil)
        #expect(steps.current == .chooseChats)
    }

    @Test func encryptedBackupMovesOn() {
        var steps = waitingForBackup()
        steps.backupsChanged([backup(60, encrypted: true)])
        #expect(steps.current == .chooseChats)
        #expect(steps.problem == nil)
    }

    @Test func wrongPasswordCanBeTypedAgain() {
        var steps = ImportSteps()
        steps.useExisting(backup(-60, encrypted: true))
        steps.failed(.wrongPassword)
        #expect(steps.current == .chooseChats)
        #expect(steps.chosenBackup == backup(-60, encrypted: true))
        #expect(steps.problem == .wrongPassword)
    }

    @Test func missingChatsGoBackToPrepare() {
        var steps = waitingForBackup()
        steps.backupsChanged([backup(60)])
        steps.failed(.chatsMissing)
        #expect(steps.current == .prepare)
        #expect(steps.problem == .chatsMissing)
        // The backup that lacked the chats must not be picked again.
        steps.confirmPrepared(now: start + 100)
        steps.backupsChanged([backup(60)])
        #expect(steps.current == .backUp)
        #expect(steps.problem == nil)
    }

    @Test func existingBackupCanBeUsed() {
        var steps = ImportSteps()
        steps.useExisting(backup(-60))
        #expect(steps.current == .chooseChats)
        #expect(steps.chosenBackup == backup(-60))
    }

    @Test func startOverKeepsAConnectedPhone() {
        var steps = waitingForBackup()
        steps.backupsChanged([backup(60)])
        steps.imported()
        #expect(steps.current == .putBack)
        steps.startOver()
        #expect(steps.current == .prepare)
        #expect(steps.chosenBackup == nil)
        steps.phoneChanged(nil)
        steps.startOver()
        #expect(steps.current == .connect)
    }
}
