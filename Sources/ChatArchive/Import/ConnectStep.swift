import ArchiveCore
import SwiftUI

struct ConnectStep: View {
    let model: ImportModel
    @State private var showsBackups = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            Note("Connect your iPhone with a cable, unlock it and tap Trust if it asks")
            Waiting("Waiting for an iPhone")
            HStack(spacing: Theme.Space.small) {
                Button("Continue without detection") { model.steps.continueWithoutPhone() }
                if !showsBackups {
                    Button("Use a backup already on this Mac") {
                        Task {
                            await model.lookForBackups()
                            if !model.hasFolder { await model.chooseFolder() }
                            showsBackups = model.hasFolder
                        }
                    }
                }
            }
            if showsBackups { ExistingBackups(model: model) }
        }
    }
}

/// Finished backups with their dates. An encrypted one says so, because it needs its password.
struct ExistingBackups: View {
    let model: ImportModel

    var body: some View {
        let finished = model.backups.filter { $0.finishedAt != nil }
        if finished.isEmpty {
            Note("There is no finished backup on this Mac")
        } else {
            VStack(spacing: 0) {
                ForEach(finished, id: \.folder) { backup in
                    HStack(spacing: Theme.Space.medium) {
                        Text(verbatim: backup.deviceName).font(Theme.body).foregroundStyle(Theme.text).lineLimit(1)
                        Spacer()
                        if backup.isEncrypted {
                            Text(verbatim: "Encrypted").font(Theme.meta).foregroundStyle(Theme.secondary)
                        }
                        Text(verbatim: backup.finishedAt.map(Stamp.full) ?? "")
                            .font(Theme.stamp)
                            .foregroundStyle(Theme.secondary)
                        Button("Use") { model.steps.useExisting(backup) }
                            .accessibilityLabel("Use the backup of \(backup.deviceName)")
                    }
                    .frame(minHeight: Theme.Size.listRow)
                }
            }
            .frame(maxWidth: Theme.Size.readingWidth - 2 * Theme.Space.large)
            .panel()
        }
    }
}
