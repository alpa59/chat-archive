import SwiftUI

struct PrepareStep: View {
    let model: ImportModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            Instructions(lines: [
                "On the iPhone, open WhatsApp > Settings > Chats > Chat backup",
                "Set Auto Backup to Off",
                "Turn off End-to-end encrypted backup",
            ])
            Note("Keep this order. With Auto Backup on and encryption off, WhatsApp could upload your chats to iCloud "
                + "without its own protection. This app cannot read WhatsApp's settings, so it cannot check them for you.")
            Button("Done") { model.steps.confirmPrepared(now: .now) }.primaryButton()
        }
    }
}
