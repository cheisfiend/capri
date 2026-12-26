import SwiftUI

/// What the address field suggests, in the side panel's tab list while the user types.
struct SuggestionList: View {
    @ObservedObject var suggester: AddressSuggester
    /// Opens the typed text, or a suggestion.
    let open: (AddressSuggestion?) -> Void

    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        VStack(spacing: 2) {
            row(index: 0, title: suggester.query, detail: typedDetail) {
                Image(systemName: isAddress ? "globe" : "magnifyingglass")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            } action: { open(nil) }

            ForEach(Array(suggester.suggestions.enumerated()), id: \.element.id) { index, suggestion in
                row(index: index + 1, title: suggestion.title, detail: detail(for: suggestion)) {
                    if suggestion.source == .search {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                    } else {
                        FaviconView(url: suggestion.url)
                    }
                } action: { open(suggestion) }
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var isAddress: Bool {
        InternalPage(address: suggester.query) != nil || AddressResolver.address(for: suggester.query) != nil
    }

    private var typedDetail: String {
        isAddress ? "Go to this address" : "Search with \(settings.values.searchEngine.title)"
    }

    private func detail(for suggestion: AddressSuggestion) -> String {
        let address = AddressResolver.displayString(for: suggestion.url)
        return switch suggestion.source {
        case .tab: "Switch to tab · \(address)"
        case .bookmark: "★ \(address)"
        case .history: address
        case .search: "Search with \(settings.values.searchEngine.title)"
        }
    }

    private func row(index: Int, title: String, detail: String, @ViewBuilder icon: () -> some View,
                     action: @escaping () -> Void) -> some View {
        let isSelected = index == suggester.selectedRow
        return HStack(spacing: 8) {
            icon().frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 42)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.22) : .clear)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, action)
    }
}
