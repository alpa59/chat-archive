import ArchiveCore
import SwiftUI

struct ChooseChatsStep: View {
    @Bindable var model: ImportModel
    @State private var filter = ""

    var body: some View {
        if let progress = model.progress {
            importing(progress)
        } else if let prepared = model.prepared {
            choice(prepared)
        } else if model.steps.chosenBackup?.isEncrypted == true, !model.isPreparing {
            PasswordForm(model: model)
        } else if model.steps.problem == nil {
            Waiting("Reading the backup").task { await model.prepare() }
        }
    }

    private func importing(_ progress: (done: Int, total: Int)) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                .frame(maxWidth: Theme.Size.readingWidth)
                .accessibilityLabel("Importing")
            Text(verbatim: "\(progress.done.formatted()) of \(progress.total.formatted()) messages")
                .font(Theme.stamp)
                .foregroundStyle(Theme.secondary)
            Button("Cancel", action: model.cancelImport).keyboardShortcut(.cancelAction)
        }
    }

    private func choice(_ prepared: PreparedImport) -> some View {
        let shown = prepared.sources.map { source in
            (variant: source.variant, chats: source.chats.filter(isShown))
        }
        let keys = Set(shown.flatMap { source in
            source.chats.map { ImportModel.ChatKey(variant: source.variant, jid: $0.jid) }
        })
        return VStack(alignment: .leading, spacing: Theme.Space.medium) {
            ForEach(prepared.withoutChats, id: \.self) { variant in
                Note("\(variant.title) is on this phone, but its chats are not in the backup. "
                    + "End-to-end encrypted backup is probably still on")
            }
            HStack(spacing: Theme.Space.small) {
                TextField("Search chats", text: $filter).textFieldStyle(.roundedBorder)
                Button("Select all") { model.chosen.formUnion(keys) }
                Button("Select none") { model.chosen.subtract(keys) }
            }
            if shown.count > 1 {
                ForEach(shown, id: \.variant) { source in
                    let title = source.variant.title
                    let own = keys.filter { $0.variant == source.variant }
                    HStack(spacing: Theme.Space.small) {
                        Text(verbatim: title).font(Theme.body).foregroundStyle(Theme.text)
                        Spacer()
                        Button("Select all") { model.chosen.formUnion(own) }
                            .accessibilityLabel("Select all, \(title)")
                        Button("Select none") { model.chosen.subtract(own) }
                            .accessibilityLabel("Select none, \(title)")
                    }
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown, id: \.variant) { source in
                        if shown.count > 1 {
                            Text(verbatim: source.variant.title)
                                .font(Theme.meta)
                                .foregroundStyle(Theme.muted)
                                .frame(minHeight: Theme.Size.listRow)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(source.chats, id: \.jid) { chat in
                            row(chat, key: .init(variant: source.variant, jid: chat.jid))
                        }
                    }
                }
                .padding(.horizontal, Theme.Space.large)
            }
            .overlay {
                if keys.isEmpty { Note("No chats found").fixedSize() }
            }
            .frame(maxHeight: .infinity)
            .background(Theme.raised, in: .rect(cornerRadius: Theme.Size.panelRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.Size.panelRadius).strokeBorder(Theme.hairline))
            Button(importLabel, action: model.startImport)
            .primaryButton()
            .disabled(model.chosen.isEmpty)
        }
    }

    private var importLabel: String {
        switch model.chosen.count {
        case 0: "Import"
        case 1: "Import 1 chat"
        case let count: "Import \(count.formatted()) chats"
        }
    }

    private func row(_ chat: SourceChat, key: ImportModel.ChatKey) -> some View {
        Toggle(isOn: Binding(
            get: { model.chosen.contains(key) },
            set: { if $0 { model.chosen.insert(key) } else { model.chosen.remove(key) } }
        )) {
            HStack(spacing: Theme.Space.medium) {
                Text(verbatim: chat.name).font(Theme.body).foregroundStyle(Theme.text).lineLimit(1)
                Spacer()
                Text(verbatim: chat.messageCount.formatted())
                    .font(Theme.stamp)
                    .foregroundStyle(Theme.secondary)
                    .accessibilityLabel("\(chat.messageCount.formatted()) messages")
                Text(verbatim: chat.lastMessageAt.map(Stamp.day) ?? "")
                    .font(Theme.stamp)
                    .foregroundStyle(Theme.muted)
                    .frame(width: Theme.Size.stampColumn - Theme.Space.page, alignment: .trailing)
            }
            .padding(.leading, Theme.Space.small)
            .frame(height: Theme.Size.chatRow)
            .contentShape(.rect)
        }
        .toggleStyle(.checkbox)
        .overlay(alignment: .bottom) { Theme.hairline.frame(height: 1) }
    }

    private func isShown(_ chat: SourceChat) -> Bool {
        filter.isEmpty || TextFolding.fold(chat.name).contains(TextFolding.fold(filter))
    }
}

/// Shown only for an encrypted backup. The password is handed to one import and stored nowhere.
private struct PasswordForm: View {
    let model: ImportModel
    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            if model.steps.problem == nil { Note(ImportError.backupEncrypted.words) }
            SecureField("Backup password", text: $password)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: Theme.Size.readingWidth / 2)
            Note("The password is used for this import only and is not saved")
            Button("Open backup") {
                let password = password
                self.password = ""
                model.tryAgain()
                Task { await model.prepare(password: password) }
            }
            .primaryButton()
            .disabled(password.isEmpty)
        }
    }
}
