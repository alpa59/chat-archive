import ArchiveCore
import QuickLook
import SwiftUI

/// A small photo, or a button for other files. Both open full size.
struct MediaView: View {
    let message: ArchivedMessage
    @Environment(MediaLoader.self) private var loader
    @State private var image: CGImage?
    @State private var isGone = false
    @State private var opened: URL?

    var body: some View {
        Group {
            if isGone {
                Text(verbatim: "Not in the iPhone backup any more").font(Theme.meta).foregroundStyle(Theme.muted)
            } else if isPicture {
                Button(action: open) {
                    ZStack(alignment: .topLeading) {
                        if let image {
                            Image(decorative: image, scale: 2)
                                .resizable()
                                .scaledToFit()
                                .clipShape(.rect(cornerRadius: Theme.Size.controlRadius))
                        }
                    }
                    // Fixed, so the conversation does not jump when the picture arrives.
                    .frame(width: Theme.Size.thumbnail, height: Theme.Size.thumbnail, alignment: .topLeading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open \(message.kind.title)")
                .task(id: loader.attempt) {
                    image = await loader.thumbnail(of: message)
                    isGone = image == nil && !loader.needsFolder && !Task.isCancelled
                }
            } else if MediaLoader.canOpen(message.media?.ending ?? "") {
                Button(message.kind == .video || message.kind == .voice ? "Play" : "Open", action: open)
                    .accessibilityLabel("Open \(message.kind.title)")
            } else {
                Text(verbatim: "This kind of file is not opened here").font(Theme.meta).foregroundStyle(Theme.muted)
            }
        }
        .quickLookPreview($opened)
        .onChange(of: opened) { _, url in
            if url == nil { MediaLoader.sweep() }
        }
    }

    private var isPicture: Bool {
        message.kind == .photo || message.kind == .sticker
    }

    private func open() {
        Task {
            opened = await loader.open(message)
            isGone = opened == nil && !loader.needsFolder
        }
    }
}
