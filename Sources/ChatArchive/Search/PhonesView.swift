import ArchiveCore
import SwiftUI

struct PhonesView: View {
    let model: SearchModel
    let importAgain: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var phoneToDelete: ArchivedPhone?
    @State private var isDeleting = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            Text(verbatim: "Phones").font(Theme.title).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(model.phones) { phone in
                    HStack(spacing: Theme.Space.medium) {
                        Text(verbatim: phone.title).font(Theme.body).foregroundStyle(Theme.text).lineLimit(1)
                        Spacer()
                        Text(verbatim: Stamp.full(phone.lastImport))
                            .font(Theme.stamp)
                            .foregroundStyle(Theme.secondary)
                            .accessibilityLabel("Last import \(Stamp.full(phone.lastImport))")
                        Button("Delete history") { phoneToDelete = phone }
                            .accessibilityLabel("Delete history of \(phone.title)")
                    }
                    .frame(minHeight: Theme.Size.chatRow)
                }
            }
            HStack(spacing: Theme.Space.small) {
                if isDeleting { Waiting("Deleting") }
                Spacer()
                Button("Import again", action: importAgain)
                Button("Done") { dismiss() }.primaryButton()
            }
        }
        .disabled(isDeleting)
        .padding(Theme.Space.page)
        .frame(width: Theme.Size.readingWidth)
        .background(Theme.background)
        .alert(
            Text(verbatim: "Delete the history of \(phoneToDelete?.title ?? "")?"),
            isPresented: Binding(get: { phoneToDelete != nil }, set: { if !$0 { phoneToDelete = nil } }),
            presenting: phoneToDelete
        ) { phone in
            Button("Delete history", role: .destructive) {
                isDeleting = true
                Task {
                    await model.deletePhone(phone)
                    isDeleting = false
                    if model.phones.isEmpty { dismiss() }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { phone in
            Text(verbatim: "\(model.messageCount(of: phone).formatted()) messages are deleted from this Mac. "
                + "The phone is not changed")
        }
    }
}

extension ArchivedPhone {
    /// The same phone can have both WhatsApp and WhatsApp Business.
    var title: String { variant == .personal ? name : "\(name), \(variant.title)" }
}
