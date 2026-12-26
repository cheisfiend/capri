import SwiftUI

/// Asks for the name and password a server wants, over the page. Other tabs stay usable.
struct SignInView: View {
    let request: SignInRequest
    /// The page's pane is the selected one, so key presses are meant for it.
    let isSelected: Bool
    /// Takes the keyboard from the page, if the page has it.
    let takeFocus: () -> Bool
    let onSignIn: (_ user: String, _ password: String) -> Void
    let onCancel: () -> Void

    @State private var user = ""
    @State private var password = ""
    @FocusState private var focus: Field?

    private enum Field { case user, password }

    var body: some View {
        ZStack {
            Color.black.opacity(0.12)
                .contentShape(Rectangle())
                .onTapGesture {}

            VStack(alignment: .leading, spacing: 12) {
                Text("Sign in to \(request.host)")
                    .font(.system(size: 13, weight: .semibold))
                Label(request.explanation, systemImage: request.isEncrypted ? "lock.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(request.isEncrypted ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                    .fixedSize(horizontal: false, vertical: true)

                TextField("Name", text: $user)
                    .textContentType(.username)
                    .focused($focus, equals: .user)
                    .onSubmit { focus = .password }
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .onSubmit { onSignIn(user, password) }

                HStack {
                    Spacer()
                    Button("Cancel", action: onCancel)
                        .keyboardShortcut(.cancelAction)
                    Button("Sign In") { onSignIn(user, password) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(user.isEmpty && password.isEmpty)
                }
            }
            .textFieldStyle(.roundedBorder)
            .padding(16)
            .frame(width: 400)
            .panelGlass(cornerRadius: 16, isFloating: true)
        }
        .onChange(of: isSelected, initial: true) { if isSelected, takeFocus() { focus = .user } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sign in to \(request.host)")
        .accessibilityAddTraits(.isModal)
    }
}
