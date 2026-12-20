import SwiftUI

/// The address field. Shows a short form of the URL at rest and the full URL while editing.
struct AddressField: View {
    @ObservedObject var tab: BrowserTab
    var isFocused: FocusState<Bool>.Binding
    var onCommit: () -> Void

    @State private var text = ""

    private var restingText: String {
        AddressResolver.displayString(for: tab.url)
    }

    private var editingText: String {
        tab.url?.absoluteString ?? ""
    }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: leadingSymbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 14)

            TextField("Search or enter address", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused(isFocused)
                .onSubmit(commit)
                .onExitCommand(perform: cancel)
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(isFocused.wrappedValue ? 0.10 : 0.055))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(isFocused.wrappedValue ? 0.6 : 0), lineWidth: 1)
        }
        .overlay(alignment: .bottom) {
            LoadingBar(progress: tab.estimatedProgress, isLoading: tab.isLoading)
                .padding(.horizontal, 6)
        }
        .onAppear { text = isFocused.wrappedValue ? editingText : restingText }
        .onChange(of: tab.url) { _, _ in
            if !isFocused.wrappedValue { text = restingText }
        }
        .onChange(of: isFocused.wrappedValue) { _, focused in
            text = focused ? editingText : restingText
        }
    }

    private var leadingSymbol: String {
        if isFocused.wrappedValue || tab.url == nil { return "magnifyingglass" }
        return tab.url?.scheme == "https" ? "lock.fill" : "globe"
    }

    private func commit() {
        let input = text
        isFocused.wrappedValue = false
        tab.load(userInput: input)
        onCommit()
    }

    private func cancel() {
        text = restingText
        isFocused.wrappedValue = false
        onCommit()
    }
}

/// A hairline progress indicator along the bottom of the address field.
private struct LoadingBar: View {
    let progress: Double
    let isLoading: Bool

    var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(.tint)
                .frame(width: proxy.size.width * max(0.05, progress), height: 2)
                .opacity(isLoading ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: progress)
                .animation(.easeOut(duration: 0.3), value: isLoading)
        }
        .frame(height: 2)
    }
}
