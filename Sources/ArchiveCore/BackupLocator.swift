import Foundation

public struct BackupInfo: Equatable, Sendable {
    public let folder: URL
    public let deviceID: String
    public let deviceName: String
    public let iosVersion: String
    /// Nil while the backup is running or was interrupted.
    public let finishedAt: Date?
    public let isEncrypted: Bool

    public init(
        folder: URL, deviceID: String, deviceName: String, iosVersion: String, finishedAt: Date?, isEncrypted: Bool
    ) {
        self.folder = folder
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.iosVersion = iosVersion
        self.finishedAt = finishedAt
        self.isEncrypted = isEncrypted
    }

    /// USB reports the device ID without its dash.
    public func matches(usbSerial: String) -> Bool {
        func plain(_ id: String) -> String { id.replacing("-", with: "").lowercased() }
        return plain(deviceID) == plain(usbSerial)
    }
}

public enum BackupLocator {
    /// Newest first, unfinished last. Folders that are not readable backups are skipped.
    public static func backups(in root: URL) throws -> [BackupInfo] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .compactMap(backup)
            .sorted { ($0.finishedAt ?? .distantPast) > ($1.finishedAt ?? .distantPast) }
    }

    private static func backup(at folder: URL) -> BackupInfo? {
        guard let info = plist("Info.plist", in: folder) else { return nil }
        let status = plist("Status.plist", in: folder)
        let isFinished = status?["SnapshotState"] as? String == "finished"
        return BackupInfo(
            folder: folder,
            deviceID: info["Unique Identifier"] as? String ?? folder.lastPathComponent,
            deviceName: info["Device Name"] as? String ?? "iPhone",
            iosVersion: info["Product Version"] as? String ?? "",
            finishedAt: isFinished ? status?["Date"] as? Date : nil,
            isEncrypted: plist("Manifest.plist", in: folder)?["IsEncrypted"] as? Bool ?? false
        )
    }

    private static func plist(_ name: String, in folder: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: folder.appending(path: name)) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }
}
