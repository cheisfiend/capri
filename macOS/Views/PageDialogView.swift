import AppKit
import SwiftUI

/// A page's alert, confirm or prompt, over the page that opened it. Other tabs stay usable.
struct PageDialogView: View {
    let dialog: PageDialog
    /// The page's pane is the selected one, so key presses are meant for it.
    let isSelected: Bool
    /// Takes the keyboard from the page, if the page has it.
    let takeFocus: () -> Bool
    let answer: (_ accepted: Bool, _ text: String, _ stopMore: Bool) -> Void

    @State private var text: String
    @State private var stopMore = false
    @State private var messageHeight: CGFloat = 16
    @FocusState private var isTextFocused: Bool

    init(dialog: PageDialog, isSelected: Bool, takeFocus: @escaping () -> Bool,
         answer: @escaping (_ accepted: Bool, _ text: String, _ stopMore: Bool) -> Void) {
        self.dialog = dialog
        self.isSelected = isSelected
        self.takeFocus = takeFocus
        self.answer = answer
        if case .prompt(let defaultText) = dialog.kind {
            _text = State(initialValue: defaultText)
        } else {
            _text = State(initialValue: "")
        }
    }

    private var isPrompt: Bool {
        if case .prompt = dialog.kind { return true }
        return false
    }

    var body: some View {
        ZStack {
            // Keeps clicks off the page, which can't respond until the dialog is answered.
            Color.black.opacity(0.12)
                .contentShape(Rectangle())
                .onTapGesture {}

            VStack(alignment: .leading, spacing: 12) {
                Text(dialog.host.isEmpty ? "This page says" : "\(dialog.host) says")
                    .font(.system(size: 13, weight: .semibold))

                if !dialog.message.isEmpty {
                    // As tall as the message, and scrolling once that is too much.
                    ScrollView {
                        messageText.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { messageHeight = $0 }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: min(messageHeight, 220))
                }

                if isPrompt {
                    TextField("", text: $text)
                        .textFieldStyle(.roundedBorder)
                        .focused($isTextFocused)
                        // The field takes Return for itself, so it never reaches the OK button.
                        .onSubmit { answer(true, text, stopMore) }
                        .accessibilityLabel(dialog.message)
                }

                HStack {
                    if dialog.isRepeated {
                        Toggle("Stop this page's dialogs", isOn: $stopMore)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                    }
                    Spacer()
                    if dialog.kind != .alert {
                        Button("Cancel") { answer(false, text, stopMore) }
                            .keyboardShortcut(.cancelAction)
                    }
                    Button("OK") { answer(true, text, stopMore) }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(16)
            .frame(width: 400)
            .panelGlass(cornerRadius: 16, isFloating: true)
        }
        .onChange(of: isSelected, initial: true) {
            // The page can't take key presses now, so Return and Escape have to come here.
            if isSelected, takeFocus() { isTextFocused = isPrompt }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Message from the page")
        .accessibilityAddTraits(.isModal)
    }

    private var messageText: some View {
        Text(dialog.message)
            .font(.system(size: 13))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}
