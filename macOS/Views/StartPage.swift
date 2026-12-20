import SwiftUI

/// What a new, empty tab shows: a quiet wordmark and a hint about the panel.
struct StartPage: View {
    var isPrivate = false

    var body: some View {
        ZStack {
            Color(nsColor: .textBackgroundColor)

            LinearGradient(
                colors: [(isPrivate ? Color.purple : Color.accentColor).opacity(isPrivate ? 0.16 : 0.10), .clear],
                startPoint: .topTrailing,
                endPoint: .bottomLeading
            )

            VStack(spacing: 14) {
                Text("Capri")
                    .font(.system(size: 64, weight: .light, design: .serif))
                    .tracking(1)
                    .foregroundStyle(Color.primary.opacity(0.85))

                if isPrivate {
                    Label("Private Window", systemImage: "hand.raised.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.purple)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.purple.opacity(0.14)))
                }

                Text(isPrivate
                     ? "Capri won't remember the pages you visit, your searches or what you type here.\nCookies and website data are erased when you close this window."
                     : "Search or type an address in the side panel.\nMove to the left edge any time to bring it back.")
                    .font(.system(size: 13))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
            }
            .padding(40)
        }
    }
}

#Preview {
    StartPage()
        .frame(width: 800, height: 500)
}
