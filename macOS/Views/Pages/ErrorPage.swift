import SwiftUI

/// Shown in place of a page that couldn't load. For certificate problems there is
/// deliberately no way to continue to the site.
struct ErrorPage: View {
    let error: LoadError
    let tryAgain: () -> Void
    let goBack: () -> Void
    var continueInsecurely: ((URL) -> Void)? = nil
    var search: ((String) -> Void)? = nil

    var body: some View {
        ZStack {
            Color(nsColor: .textBackgroundColor)

            VStack(spacing: 16) {
                Image(systemName: error.isCertificateProblem || error.insecureURL != nil ? "lock.trianglebadge.exclamationmark" : "exclamationmark.triangle")
                    .font(.system(size: 46, weight: .light))
                    .foregroundStyle(error.isCertificateProblem ? Color.red : (error.insecureURL != nil ? Color.orange : Color.secondary))
                    .symbolRenderingMode(.hierarchical)

                Text(error.title)
                    .font(.system(size: 26, weight: .semibold))
                    .multilineTextAlignment(.center)

                Text(error.message)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
                    .fixedSize(horizontal: false, vertical: true)

                if let url = error.url {
                    Text(url.absoluteString)
                        .font(.system(size: 12).monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 480)
                        .textSelection(.enabled)
                }

                HStack(spacing: 10) {
                    Button(error.isCertificateProblem ? "Go Back to Safety" : "Go Back", action: goBack)
                        .keyboardShortcut(error.isCertificateProblem ? .defaultAction : .cancelAction)
                    if let insecure = error.insecureURL, let continueInsecurely {
                        Button("Continue to Site (Not Secure)") { continueInsecurely(insecure) }
                    } else if !error.isCertificateProblem {
                        if let text = error.searchText, let search {
                            Button("Search for “\(text.truncated(to: 24))”") { search(text) }
                        }
                        Button("Try Again", action: tryAgain)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .controlSize(.large)
                .padding(.top, 6)

                if error.isCertificateProblem && error.insecureURL == nil {
                    Text("To protect you, Capri won't open sites whose identity can't be verified.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(40)
        }
    }
}
