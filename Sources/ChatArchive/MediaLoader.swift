import ArchiveCore
import SwiftUI
import UniformTypeIdentifiers

/// Shows photos and other files straight from the iPhone backup.
@MainActor @Observable
final class MediaLoader {
    /// The app has lost, or never had, access to the backup folder.
    private(set) var needsFolder = false
    /// Changes when it is worth trying again.
    private(set) var attempt = 0

    @ObservationIgnored private let access: BackupFolderAccess
    /// In memory only.
    @ObservationIgnored private let thumbnails = NSCache<NSNumber, CGImage>()

    init(access: BackupFolderAccess) { self.access = access }

    func chooseFolder() {
        guard access.requestAccess() != nil else { return }
        needsFolder = false
        attempt += 1
    }

    /// Nil when the backup no longer has the file.
    func thumbnail(of message: ArchivedMessage) async -> CGImage? {
        let id = NSNumber(value: message.id)
        if let image = thumbnails.object(forKey: id) { return image }
        guard let media = message.media else { return nil }
        let pixels = Theme.Size.thumbnail * 2
        guard let image = await read(media, { Self.image($0, pixels: pixels) }) ?? nil else { return nil }
        thumbnails.setObject(image, forKey: id)
        return image
    }

    /// The one temporary copy that Quick Look needs. The one before it is removed.
    func open(_ message: ArchivedMessage) async -> URL? {
        Self.sweep()
        guard let media = message.media, Self.canOpen(media.ending) else { return nil }
        let file = Self.folder.appending(path: message.kind.title).appendingPathExtension(media.ending)
        return await read(media) { data in
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            return (try? data.write(to: file)).map { file }
        } ?? nil
    }

    /// Web pages and the like could load something from the internet.
    nonisolated static func canOpen(_ ending: String) -> Bool {
        guard let type = UTType(filenameExtension: ending), !type.isDynamic else { return false }
        return ![.html, .svg, .webArchive, .internetLocation, .xml].contains { type.conforms(to: $0) }
    }

    nonisolated static func sweep() { try? FileManager.default.removeItem(at: folder) }

    private nonisolated static let folder = FileManager.default.temporaryDirectory.appending(path: "Open file")

    private func read<T: Sendable>(_ media: MediaFile, _ body: @escaping @Sendable (Data) -> T) async -> T? {
        do {
            let result = try await access.withAccess { body(try media.data(in: $0)) }
            if result == nil { needsFolder = true }
            return result
        } catch {
            return nil
        }
    }

    private nonisolated static func image(_ data: Data, pixels: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary)
    }
}
