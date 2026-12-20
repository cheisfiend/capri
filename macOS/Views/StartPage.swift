import SwiftUI

/// What a new, empty tab shows: a quiet wordmark and a hint about the panel.
struct StartPage: View {
    var body: some View {
        ZStack {
            Color(nsColor: .textBackgroundColor)

            LinearGradient(
                colors: [Color.accentColor.opacity(0.10), .clear],
                startPoint: .topTrailing,
                endPoint: .bottomLeading
            )

            VStack(spacing: 14) {
                Text("Capri")
                    .font(.system(size: 64, weight: .light, design: .serif))
                    .tracking(1)
                    .foregroundStyle(Color.primary.opacity(0.85))

                Text("Search or type an address in the side panel.\nMove to the left edge any time to bring it back.")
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
