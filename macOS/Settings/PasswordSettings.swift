import AuthenticationServices
import SwiftUI

/// Where passwords and passkeys come from. Capri doesn't store any itself.
struct PasswordSettings: View {
    @StateObject private var passkeys = Passkeys()

    var body: some View {
        Form {
            Section {
                LabeledContent("Saved passwords") {
                    Button("Open Passwords…") { Self.openPasswords() }
                }
                LabeledContent("Password apps") {
                    Button("AutoFill Settings…") { ASSettingsHelper.openCredentialProviderAppSettings { _ in } }
                }
            } footer: {
                Text("Your passwords stay in Apple Passwords, or in another password app you turn on in AutoFill Settings. Capri doesn't keep any. To fill one in, click the field on the page, open the Edit menu and choose AutoFill, then Passwords.")
            }

            Section {
                LabeledContent("Passkeys on websites") {
                    switch passkeys.state {
                    case .unavailable: Text("Not available in this build").foregroundStyle(.secondary)
                    case .notAsked: Button("Allow Passkeys…") { Task { await passkeys.ask() } }
                    case .allowed: Text("Allowed").foregroundStyle(.secondary)
                    case .denied:
                        Button("Open System Settings…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            } footer: {
                Text(passkeys.state == .unavailable
                     ? "Apple has to approve each browser for passkeys, and this copy of Capri isn't signed with that approval. Use a password or another way to sign in for now."
                     : "Lets websites offer to sign you in with a passkey or security key.")
            }
        }
        .formStyle(.grouped)
        .frame(height: 320)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in passkeys.refresh() }
    }

    /// The Passwords app, or the same list in System Settings before macOS 15.
    static func openPasswords() {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Passwords") {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.Passwords-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
