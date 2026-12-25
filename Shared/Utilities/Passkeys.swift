import AuthenticationServices

/// Permission to use passkeys and security keys on websites.
///
/// WebKit does the work once two things are true: Capri is signed with Apple's web browser
/// permission (see docs/PASSWORDS.md), and the user said yes to the system's question.
@MainActor
final class Passkeys: ObservableObject {

    enum State {
        /// This build of Capri isn't signed for it.
        case unavailable
        case notAsked, allowed, denied
    }

    @Published private(set) var state: State = .unavailable

    init() { refresh() }

    func refresh() {
        guard AppCapabilities.passkeys else { return }
        if #available(iOS 17.4, *) {
            state = Self.state(ASAuthorizationWebBrowserPublicKeyCredentialManager().authorizationStateForPlatformCredentials)
        }
    }

    func ask() async {
        guard AppCapabilities.passkeys else { return }
        if #available(iOS 17.4, *) {
            let manager = ASAuthorizationWebBrowserPublicKeyCredentialManager()
            state = await withCheckedContinuation { answer in
                manager.requestAuthorizationForPublicKeyCredentials { answer.resume(returning: Self.state($0)) }
            }
        }
    }

    @available(iOS 17.4, *)
    private nonisolated static func state(_ state: ASAuthorizationWebBrowserPublicKeyCredentialManager.AuthorizationState) -> State {
        switch state {
        case .authorized: .allowed
        case .denied: .denied
        default: .notAsked
        }
    }
}
