import ArchiveCore
import SwiftUI

/// The open archive: search, and the import guide on top of it.
@MainActor @Observable
final class Workspace {
    let search: SearchModel
    let importer: ImportModel
    let media: MediaLoader
    /// Nil until the archive has been read once.
    var showsImport: Bool?

    init(search: SearchModel, importer: ImportModel, media: MediaLoader) {
        self.media = media
        self.search = search
        self.importer = importer
    }

    func start() async {
        await search.reload()
        if showsImport == nil { showsImport = search.phones.isEmpty }
    }

    func closeImport() {
        if importer.steps.current == .putBack { importer.startOver() }
        showsImport = false
    }
}

/// Opens the archive, and only after the lock.
@MainActor @Observable
final class AppModel {
    enum State {
        case locked
        case failed(String)
        case open(Workspace)
    }

    private(set) var state = State.locked
    let demo: DemoScreen?
    private(set) var isDemoReady = false

    init() {
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--demo") {
            demo = arguments.dropFirst(index + 1).first.flatMap(DemoScreen.init) ?? .connect
        } else {
            demo = nil
        }
        // A demo beside the real app must leave a running import's working copies alone.
        ImportService.sweep(demo == nil ? Self.workFolder : Self.demoFolder)
        if demo == nil { MediaLoader.sweep() }
        if let demo { openDemo(demo) }
    }

    func unlocked() {
        do {
            let folder = URL.applicationSupportDirectory.appending(path: "Chat Archive", directoryHint: .isDirectory)
            let store = try ArchiveStore(folder: folder)
            let access = BackupFolderAccess()
            state = .open(Workspace(
                search: SearchModel(store: store),
                importer: ImportModel(
                    service: ImportService(store: store, workFolder: Self.workFolder), access: access),
                media: MediaLoader(access: access)))
        } catch ArchiveError.newerVersion {
            state = .failed("This archive was made by a newer version of Chat Archive")
        } catch {
            state = .failed("The archive on this Mac could not be opened")
        }
    }

    private static let workFolder = FileManager.default.temporaryDirectory.appending(path: "Import")
    private static let demoFolder = FileManager.default.temporaryDirectory.appending(path: "Demo")

    private func openDemo(_ screen: DemoScreen) {
        isDemoReady = true
        let backups = Self.demoFolder.appending(path: "Backup", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
            let store = try ArchiveStore(folder: Self.demoFolder.appending(path: "Archive"))
            let access = BackupFolderAccess(demoFolder: backups)
            let model = ImportModel(
                service: ImportService(store: store, workFolder: Self.demoFolder.appending(path: "Import")),
                access: access, watchesUSB: false)
            let workspace = Workspace(
                search: SearchModel(store: store), importer: model, media: MediaLoader(access: access))
            workspace.showsImport = true
            state = .open(workspace)

            if screen == .connect { return try DemoData.makeBackup(in: backups) }
            model.steps.phoneChanged(DemoData.phone)
            if screen == .prepare { return try DemoData.makeBackup(in: backups) }
            if screen == .chatsMissing { return model.steps.failed(.chatsMissing) }
            model.steps.confirmPrepared(now: .distantPast)
            if screen == .backUp { return }
            // The Back up step finds this one by itself.
            try DemoData.makeBackup(in: backups, encrypted: screen == .encrypted || screen == .wrongPassword)
            if screen == .encrypted { return }

            isDemoReady = false
            Task {
                defer { isDemoReady = true }
                await model.lookForBackups()
                switch screen {
                case .wrongPassword: model.steps.failed(.wrongPassword)
                case .noWhatsApp: model.steps.failed(.whatsAppNotFound)
                case .unknownLayout: model.steps.failed(.unfamiliarDatabase(missing: ["ZWAMESSAGE.ZSTANZAID"]))
                case .noSpace: model.steps.failed(.notEnoughSpace(neededBytes: 2_400_000_000))
                case .unreadable: model.steps.failed(.unreadable(code: 26))
                case .putBack, .search:
                    await model.prepare()
                    model.chosen = Set(model.prepared?.sources.flatMap { source in
                        source.chats.map { .init(variant: source.variant, jid: $0.jid) }
                    } ?? [])
                    model.startImport()
                    while model.steps.current != .putBack { try? await Task.sleep(for: .milliseconds(50)) }
                    guard screen == .search else { return }
                    // The window reloads by itself after an import. Let it finish first.
                    try? await Task.sleep(for: .milliseconds(300))
                    workspace.closeImport()
                    let words = CommandLine.arguments.firstIndex(of: "--words")
                    workspace.search.text = words.map { CommandLine.arguments[$0 + 1] } ?? "lighthouse"
                    await workspace.search.update()
                    await workspace.search.move(by: 0)
                default: break
                }
            }
        } catch {
            state = .failed("The demo data could not be made")
        }
    }
}
