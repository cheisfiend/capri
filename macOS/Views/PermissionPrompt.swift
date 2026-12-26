import SwiftUI

/// Capri's question when a site asks for the camera, microphone, location or notifications.
/// Sits at the top of the page, so it is clear which page is asking.
///
/// The page decides when this appears, so nothing the user was about to do can answer it: no
/// button takes Return, and clicks don't count for a moment.
struct PermissionPrompt: View {
    let request: PermissionRequest
    let isPrivate: Bool
    let answer: (_ allowed: Bool, _ remember: Bool) -> Void

    @State private var remember = false
    @State private var isReady = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: request.symbolName)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.accentColor.opacity(0.14)))

                VStack(alignment: .leading, spacing: 3) {
                    (Text(request.host).bold() + Text(" wants to \(request.phrase)."))
                        .font(.system(size: 13))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(isPrivate
                         ? "Your answer lasts until this page closes."
                         : "You can change this later in Settings › Websites.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                if !isPrivate {
                    Toggle("Remember for this website", isOn: $remember)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                }
                Spacer()
                Button("Don't Allow") { answer(false, remember) }
                    .keyboardShortcut(.cancelAction)
                Button("Allow") { answer(true, remember) }
            }
            .controlSize(.regular)
            .allowsHitTesting(isReady)
            .disabled(!isReady)
        }
        .padding(16)
        .frame(width: 400)
        .panelGlass(cornerRadius: 16, isFloating: true)
        .task {
            try? await Task.sleep(for: .milliseconds(600))
            isReady = true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Permission request")
    }
}
