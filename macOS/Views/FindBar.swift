import SwiftUI

/// The small bar for Find in page (⌘F), floating over the top trailing corner of the page.
struct FindBar: View {
    @ObservedObject var find: FindInPage
    let onClose: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            TextField("Find in page", text: $find.query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .frame(width: 170)
                .focused($isFocused)
                .onSubmit {
                    Task { await find.next() }
                    // Return keeps the field focused, so it can be pressed again.
                    isFocused = true
                }
                .onExitCommand(perform: onClose)

            if find.hasNoMatch {
                Text("Not found")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            PanelIconButton(systemName: "chevron.up", help: "Find Previous (⇧⌘G)") {
                Task { await find.previous() }
            }
            .disabled(find.query.isEmpty)
            PanelIconButton(systemName: "chevron.down", help: "Find Next (⌘G)") {
                Task { await find.next() }
            }
            .disabled(find.query.isEmpty)
            PanelIconButton(systemName: "xmark", help: "Close (Esc)", action: onClose)
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 38)
        .panelGlass(cornerRadius: 12, isFloating: true)
        .onAppear { isFocused = true }
        .onReceive(find.focusRequests) { isFocused = true }
        .onChange(of: find.query) { Task { await find.queryChanged() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Find in page")
    }
}
