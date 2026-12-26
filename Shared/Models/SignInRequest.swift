import Foundation

/// A server asking for a name and password with HTTP sign-in, as routers, storage boxes and
/// staging sites do. The request waits until it is answered, so it must always be answered once.
@MainActor
final class SignInRequest: Identifiable {
    typealias Answer = @MainActor (URLSession.AuthChallengeDisposition, URLCredential?) -> Void

    let id = UUID()
    /// The server asking, with its port when that isn't the usual one.
    let host: String
    /// What the server calls the area, if anything. Its own words, so never shown as Capri's.
    let realm: String
    /// Whether the name and password travel encrypted.
    let isEncrypted: Bool
    /// Whether the last answer was refused.
    let isRetry: Bool

    private let space: URLProtectionSpace
    private var answers: [Answer]

    init?(_ challenge: URLAuthenticationChallenge, answer: @escaping Answer) {
        let space = challenge.protectionSpace
        let methods = [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest]
        guard methods.contains(space.authenticationMethod), !space.isProxy(),
              let origin = SiteOrigin(scheme: space.protocol ?? "http", host: space.host, port: space.port) else { return nil }
        self.space = space
        host = origin.title
        realm = space.realm ?? ""
        isEncrypted = space.receivesCredentialSecurely || origin.scheme == "https"
        isRetry = challenge.previousFailureCount > 0
        answers = [answer]
    }

    /// The words under the prompt's title.
    var explanation: String {
        [isRetry ? "That name or password wasn't right." : nil,
         realm.isEmpty ? nil : "The server says: “\(realm.prefix(120))”.",
         isEncrypted ? "The connection is encrypted."
             : "The connection isn't encrypted, so others on your network could read your name and password."]
            .compactMap { $0 }.joined(separator: " ")
    }

    /// Takes on a second question for the same area, so one answer serves both.
    func joins(_ other: SignInRequest) -> Bool {
        guard space == other.space else { return false }
        answers += other.answers
        other.answers = []
        return true
    }

    /// Signs in. The name and password are kept until Capri quits, and never written to disk.
    func signIn(user: String, password: String) {
        finish(.useCredential, URLCredential(user: user, password: password, persistence: .forSession))
    }

    /// Goes on without signing in, which shows whatever the server says to strangers.
    func decline() { finish(.rejectProtectionSpace, nil) }

    /// Gives up on the load, for a page that goes away before the user answers.
    func cancel() { finish(.cancelAuthenticationChallenge, nil) }

    private func finish(_ disposition: URLSession.AuthChallengeDisposition, _ credential: URLCredential?) {
        let waiting = answers
        answers = []
        waiting.forEach { $0(disposition, credential) }
    }
}
