import AppKit
import SwiftUI

struct BackUpStep: View {
    let model: ImportModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            Note("In Finder, click Back Up Now")
            Instructions(lines: [
                "Select \(model.phoneName) in Finder",
                "Choose \u{201C}Back up all of the data on your iPhone to this Mac\u{201D}",
                "Click Back Up Now",
            ])
            Note("\u{201C}Encrypt local backup\u{201D} can be on or off. If it is on, you need its password in the next step")
            if model.hasFolder {
                Waiting("Waiting for the backup")
                openFinder.primaryButton()
            } else {
                Note("When Finder has started the backup, choose the folder it is saved in, so this app can read it. "
                    + "On a Mac that has never backed up an iPhone, the folder appears when the first backup starts.")
                HStack(spacing: Theme.Space.small) {
                    openFinder
                    Button("Choose backup folder") { Task { await model.chooseFolder() } }.primaryButton()
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await model.lookForBackups()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var openFinder: some View {
        Button("Open Finder") {
            NSWorkspace.shared.open(URL(filePath: "/System/Library/CoreServices/Finder.app"))
        }
    }
}
