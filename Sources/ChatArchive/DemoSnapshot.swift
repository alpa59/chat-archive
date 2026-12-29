import AppKit

/// `--demo <screen> --snapshot [dark]` writes the window as a PNG to standard output and quits.
/// Only called in demo mode, so it never shows a real chat.
@MainActor
enum DemoSnapshot {
    static func takeIfAsked(when isReady: () -> Bool) async {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--snapshot") else { return }
        if arguments.dropFirst(index + 1).first == "dark" { NSApp.appearance = NSAppearance(named: .darkAqua) }
        while !isReady() { try? await Task.sleep(for: .milliseconds(50)) }
        try? await Task.sleep(for: .seconds(1))
        guard let view = NSApp.windows.first(where: \.isVisible)?.contentView?.superview,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        FileHandle.standardOutput.write(bitmap.representation(using: .png, properties: [:]) ?? Data())
        exit(0)
    }
}
