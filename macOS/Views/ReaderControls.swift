import SwiftUI

/// Reader Mode's one button, in the corner of the article: text size, typeface and theme.
struct ReaderControls: View {
    let onClose: () -> Void

    @ObservedObject private var store = SettingsStore.shared
    @State private var isOpen = false
    @State private var isHovering = false

    private var style: Binding<ReaderStyle> { $store.values.readerStyle }

    var body: some View {
        HStack(spacing: 0) {
            PanelIconButton(systemName: "textformat.size", help: "Text and Colors", isActive: isOpen) { isOpen.toggle() }
                .popover(isPresented: $isOpen, arrowEdge: .bottom) { options }
            PanelIconButton(systemName: "xmark", help: "Close Reader Mode (⇧⌘R)", action: onClose)
        }
        .padding(3)
        .panelGlass(cornerRadius: 11, isFloating: false)
        .opacity(isHovering || isOpen ? 1 : 0.55)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovering)
    }

    private var options: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                ForEach(ReaderStyle.Theme.allCases) { theme in
                    ThemeButton(theme: theme, isSelected: style.wrappedValue.theme == theme) { style.wrappedValue.theme = theme }
                }
            }

            Picker("Typeface", selection: style.typeface) {
                ForEach(ReaderStyle.Typeface.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack {
                Button { style.wrappedValue.makeSmaller() } label: {
                    Image(systemName: "textformat.size.smaller").frame(maxWidth: .infinity)
                }
                .disabled(style.wrappedValue.size == ReaderStyle.sizes.first)
                .help("Smaller Text (⌘−)")
                Button { style.wrappedValue.makeLarger() } label: {
                    Image(systemName: "textformat.size.larger").frame(maxWidth: .infinity)
                }
                .disabled(style.wrappedValue.size == ReaderStyle.sizes.last)
                .help("Larger Text (⌘+)")
            }
        }
        .padding(16)
        .frame(width: 240)
    }
}

private struct ThemeButton: View {
    let theme: ReaderStyle.Theme
    let isSelected: Bool
    let action: () -> Void

    private static let light = Color(red: 0.98, green: 0.98, blue: 0.99), dark = Color(red: 0.11, green: 0.11, blue: 0.12)
    private static let sepia = Color(red: 0.97, green: 0.94, blue: 0.88)

    private var fill: AnyShapeStyle {
        switch theme {
        case .auto: AnyShapeStyle(LinearGradient(
            stops: [.init(color: Self.light, location: 0.5), .init(color: Self.dark, location: 0.5)],
            startPoint: .topLeading, endPoint: .bottomTrailing))
        case .light: AnyShapeStyle(Self.light)
        case .sepia: AnyShapeStyle(Self.sepia)
        case .dark: AnyShapeStyle(Self.dark)
        }
    }

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(fill)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
                .frame(width: 32, height: 32)
                .padding(3)
                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: isSelected ? 2 : 0))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(theme.title)
        .accessibilityLabel(theme.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
