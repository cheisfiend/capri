import SwiftUI

/// One line in a search overlay.
struct SearchRow: Identifiable {
    enum Icon {
        case symbol(String)
        case site(URL?)
    }

    let id: String
    let icon: Icon
    let title: String
    var detail = ""
    let action: () -> Void
}

/// A floating field with a list of results under it, driven from the keyboard: arrows move,
/// Return chooses and Escape closes.
struct SearchOverlay: View {
    let prompt: String
    let emptyText: String
    /// The results for what is typed, best first.
    let rows: (String) -> [SearchRow]
    /// Called as the user types, for results that take a moment to find.
    var onQuery: (String) -> Void = { _ in }
    let onClose: () -> Void

    @State private var query = ""
    @State private var selection = 0
    @FocusState private var isFocused: Bool

    var body: some View {
        let results = rows(query)

        ZStack(alignment: .top) {
            // A click anywhere else closes the overlay.
            Color.black.opacity(0.08)
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField(prompt, text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 17))
                        .focused($isFocused)
                        .onSubmit { choose(results) }
                        .onExitCommand(perform: onClose)
                        .onKeyPress(.downArrow) { move(1, in: results) }
                        .onKeyPress(.upArrow) { move(-1, in: results) }
                }
                .padding(.horizontal, 16)
                .frame(height: 48)

                Divider().opacity(0.5)

                if results.isEmpty {
                    Text(emptyText)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 64)
                } else {
                    list(results)
                }
            }
            .frame(width: 560)
            // The overlay lies on top of the page's text, which would show through glass alone.
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .panelGlass(cornerRadius: 18, isFloating: true)
            .padding(.top, 90)
        }
        .onAppear { isFocused = true }
        .onChange(of: query) {
            selection = 0
            onQuery(query)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(prompt)
        .accessibilityAddTraits(.isModal)
    }

    private func list(_ results: [SearchRow]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 2) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { index, row in
                        SearchRowView(row: row, isSelected: index == selection)
                            .onTapGesture { choose(row) }
                            .accessibilityAction { choose(row) }
                    }
                }
                .padding(8)
            }
            .scrollIndicators(.never)
            .frame(height: min(CGFloat(results.count) * (SearchRowView.height + 2) + 14, 368))
            .onChange(of: selection) { _, index in
                if results.indices.contains(index) { proxy.scrollTo(results[index].id) }
            }
        }
    }

    private func move(_ offset: Int, in results: [SearchRow]) -> KeyPress.Result {
        guard !results.isEmpty else { return .handled }
        selection = (selection + offset + results.count) % results.count
        return .handled
    }

    private func choose(_ results: [SearchRow]) {
        if results.indices.contains(selection) { choose(results[selection]) }
    }

    private func choose(_ row: SearchRow) {
        onClose()
        row.action()
    }
}

private struct SearchRowView: View {
    static let height: CGFloat = 38

    let row: SearchRow
    let isSelected: Bool
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 10) {
            switch row.icon {
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
            case .site(let url):
                FaviconView(url: url, size: 18)
            }
            Text(row.title)
                .font(.system(size: 13))
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 12)
            Text(row.detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 10)
        .frame(height: Self.height)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(isHovering ? 0.05 : 0))
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
