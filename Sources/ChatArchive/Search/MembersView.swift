import ArchiveCore
import SwiftUI

/// The people in a group, with their numbers.
struct MembersView: View {
    let model: SearchModel
    let chat: ArchivedChat
    /// Nil until they are read.
    @State private var members: [ArchivedMember]?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            if let members {
                if members.isEmpty {
                    Note("No members here yet. Import this chat again to add them")
                } else {
                    Text(verbatim: members.count == 1 ? "1 member" : "\(members.count.formatted()) members")
                        .font(Theme.bodyMedium)
                        .foregroundStyle(Theme.text)
                        .accessibilityAddTraits(.isHeader)
                    Note("People who have left can be included")
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(members) { row($0) }
                        }
                    }
                    .frame(height: min(CGFloat(members.count) * Theme.Size.listRow, Theme.Size.memberList))
                }
            }
        }
        .padding(Theme.Space.large)
        .frame(width: Theme.Size.memberPanel, alignment: .leading)
        .task { members = await model.members(of: chat) }
    }

    private func row(_ member: ArchivedMember) -> some View {
        HStack(spacing: Theme.Space.medium) {
            Text(verbatim: member.phoneNumber == member.name ? "No name" : member.name)
                .font(Theme.body)
                .foregroundStyle(member.phoneNumber == member.name ? Theme.secondary : Theme.text)
                .lineLimit(1)
                .help(Text(verbatim: member.name))
            Spacer()
            Text(verbatim: member.phoneNumber ?? "Number hidden")
                .font(Theme.stamp)
                .foregroundStyle(Theme.secondary)
                .fixedSize()
        }
        .textSelection(.enabled)
        .frame(height: Theme.Size.listRow)
        .accessibilityElement(children: .combine)
    }
}
