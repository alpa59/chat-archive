import AppKit

/// Read-only access to the iPhone backup folder, granted by the owner in an open panel.
@MainActor
final class BackupFolderAccess {
    private let bookmarkKey = "backupFolderBookmark"
    /// Invented backups. When set, the real folder is never asked for or opened.
    private let demoFolder: URL?

    init(demoFolder: URL? = nil) { self.demoFolder = demoFolder }

    func requestAccess() -> URL? {
        if let demoFolder { return demoFolder }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = Self.defaultFolder
        panel.message = "Choose the folder named Backup"
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }

        guard let bookmark = try? url.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess]
        ) else { return nil }
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        return url
    }

    /// Keeps the folder open until `body` ends, which runs off the main thread. Nil when no folder has been granted.
    func withAccess<T: Sendable>(_ body: @Sendable (URL) async throws -> T) async throws -> T? {
        if let demoFolder { return try await body(demoFolder) }
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: bookmark,
            options: .withSecurityScope,
            bookmarkDataIsStale: &isStale
        ), !isStale, url.startAccessingSecurityScopedResource() else { return nil }
        defer { url.stopAccessingSecurityScopedResource() }
        return try await body(url)
    }

    // Inside the sandbox NSHomeDirectory() is the container, so ask the user database.
    private static var defaultFolder: URL? {
        guard let home = getpwuid(getuid())?.pointee.pw_dir else { return nil }
        return URL(filePath: String(cString: home), directoryHint: .isDirectory)
            .appending(path: "Library/Application Support/MobileSync/Backup", directoryHint: .isDirectory)
    }
}
