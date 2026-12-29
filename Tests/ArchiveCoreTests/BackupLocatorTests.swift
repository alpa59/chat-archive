import Foundation
import Testing
@testable import ArchiveCore

@Suite struct BackupLocatorTests {
    private let day1 = Date(timeIntervalSince1970: 1_767_225_600)
    private let day3 = Date(timeIntervalSince1970: 1_767_398_400)

    @Test func finishedBackupIsRead() throws {
        try Fixtures.withTemporaryFolder { root in
            try Fixtures.makeBackup(in: root, finished: day1)
            let backup = try #require(try BackupLocator.backups(in: root).first)
            #expect(backup.finishedAt == day1)
            #expect(backup.isEncrypted == false)
            #expect(backup.deviceName == "Test iPhone")
            #expect(backup.iosVersion == "19.2")
            #expect(backup.deviceID == "00008110-000A1B2C3D4E5F60")
        }
    }

    @Test func runningBackupHasNoFinishDate() throws {
        try Fixtures.withTemporaryFolder { root in
            try Fixtures.makeBackup(in: root, finished: nil)
            let backups = try BackupLocator.backups(in: root)
            #expect(backups.count == 1)
            #expect(backups.first?.finishedAt == nil)
        }
    }

    @Test func missingStatusFileIsUnfinished() throws {
        try Fixtures.withTemporaryFolder { root in
            let folder = try Fixtures.makeBackup(in: root)
            try FileManager.default.removeItem(at: folder.appending(path: "Status.plist"))
            let backups = try BackupLocator.backups(in: root)
            #expect(backups.count == 1)
            #expect(backups.first?.finishedAt == nil)
        }
    }

    @Test func encryptedBackupIsFlagged() throws {
        try Fixtures.withTemporaryFolder { root in
            try Fixtures.makeBackup(in: root, encrypted: true)
            #expect(try BackupLocator.backups(in: root).map(\.isEncrypted) == [true])
        }
    }

    @Test func unrelatedFoldersAreIgnored() throws {
        try Fixtures.withTemporaryFolder { root in
            try FileManager.default.createDirectory(
                at: root.appending(path: "Something else"), withIntermediateDirectories: false)
            try Data("loose".utf8).write(to: root.appending(path: "loose.txt"))
            #expect(try BackupLocator.backups(in: root) == [])
        }
    }

    @Test func newestFirstUnfinishedLast() throws {
        try Fixtures.withTemporaryFolder { root in
            try Fixtures.makeBackup(in: root, deviceID: "A", finished: day1)
            try Fixtures.makeBackup(in: root, deviceID: "B", finished: nil)
            try Fixtures.makeBackup(in: root, deviceID: "C", finished: day3)
            #expect(try BackupLocator.backups(in: root).map(\.finishedAt) == [day3, day1, nil])
        }
    }

    @Test func usbSerialMatchesWithoutDash() throws {
        try Fixtures.withTemporaryFolder { root in
            try Fixtures.makeBackup(in: root)
            let backup = try #require(try BackupLocator.backups(in: root).first)
            #expect(backup.matches(usbSerial: "00008110000A1B2C3D4E5F60"))
            #expect(backup.matches(usbSerial: "00008110000a1b2c3d4e5f60"))
            #expect(!backup.matches(usbSerial: "00008110000A1B2C3D4E5F61"))
            #expect(!backup.matches(usbSerial: ""))
        }
    }

    @Test func damagedBackupDoesNotHideTheOthers() throws {
        try Fixtures.withTemporaryFolder { root in
            let damaged = try Fixtures.makeBackup(in: root, deviceID: "A")
            try Data("not a plist".utf8).write(to: damaged.appending(path: "Info.plist"))
            try Fixtures.makeBackup(in: root, deviceID: "B")
            #expect(try BackupLocator.backups(in: root).map(\.deviceID) == ["B"])
        }
    }
}
