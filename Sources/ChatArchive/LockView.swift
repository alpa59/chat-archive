import LocalAuthentication
import SwiftUI

/// Touch ID or the Mac password, each time the app opens.
struct LockView: View {
    let unlocked: () -> Void
    @State private var message = "Unlock to see your chats"
    @State private var canUnlock = true

    var body: some View {
        VStack(spacing: Theme.Space.large) {
            Text(verbatim: "Chat Archive").font(Theme.title).foregroundStyle(Theme.text)
            Text(verbatim: message)
                .font(Theme.body)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
            if canUnlock {
                Button("Unlock") { Task { await unlock() } }.primaryButton()
            }
        }
        .frame(maxWidth: Theme.Size.readingWidth / 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .task { await unlock() }
    }

    private func unlock() async {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            canUnlock = error?.code != LAError.passcodeNotSet.rawValue
            if !canUnlock {
                message = "Chat Archive needs a password on this Mac. Set one in System Settings, then open the app again"
            }
            return
        }
        if (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "open your chats")) == true {
            unlocked()
        }
    }
}
