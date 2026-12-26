import SwiftUI
import WebKit

/// The whole screen: the page, with a bar at the bottom on a narrow screen and Capri's floating
/// side panel on a wide one.
struct BrowserScreen: View {
    @ObservedObject var model: BrowserModel
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var storage = StorageProblems.shared

    var body: some View {
        Group {
            if width == .regular { wide } else { narrow }
        }
        .overlay {
            // Keeps private pages out of the picture iOS takes for the app switcher.
            if model.isPrivate, phase != .active { Color(.systemBackground).ignoresSafeArea() }
        }
        .tint(model.isPrivate ? .purple : .accentColor)
        .overlay(alignment: .top) {
            if let notice = model.notice {
                Text(notice)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassSurface(cornerRadius: 20)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .address: AddressSheet(model: model)
            case .tabs: NavigationStack { PanelList(model: model).toolbar { DoneButton() } }
            case .bookmarks: BookmarksSheet(model: model)
            case .history: HistorySheet(model: model)
            case .settings: MobileSettings(model: model)
            }
        }
        .alert("Open another app?", isPresented: Binding(get: { model.externalLink != nil }, set: { if !$0 { model.externalLink = nil } }),
               presenting: model.externalLink) { link in
            Button("Open") { UIApplication.shared.open(link.url) }
            Button("Cancel", role: .cancel) {}
        } message: { link in
            Text("\(link.host ?? "A page") wants to open a link in another app.")
        }
        .alert("Problem with Capri's Files", isPresented: Binding(get: { storage.current != nil }, set: { if !$0 { storage.dismiss() } }),
               presenting: storage.current) { _ in
            Button("OK") {}
        } message: { problem in
            Text(problem.message)
        }
    }

    private var narrow: some View {
        VStack(spacing: 0) {
            page
            if let tab = model.selectedTab { BottomBar(model: model, tab: tab, reader: tab.reader).id(tab.id) }
        }
        // WebKit makes room for the keyboard itself; the bar stays where it is.
        .ignoresSafeArea(.keyboard)
        .background(Color(.systemBackground))
    }

    private var wide: some View {
        page
            .ignoresSafeArea(.keyboard)
            .overlay(alignment: .leading) {
                if model.isPanelOpen {
                    NavigationStack { SidePanelContent(model: model) }
                        .frame(width: 320)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .glassSurface(cornerRadius: 22)
                        .shadow(color: .black.opacity(0.18), radius: 24, y: 8)
                        .padding(12)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                } else {
                    // The left edge brings the panel back: point at it, or tap the handle.
                    edge.transition(.opacity)
                }
            }
    }

    private var edge: some View {
        Button {
            withAnimation(.snappy) { model.isPanelOpen = true }
        } label: {
            Capsule()
                .fill(.secondary)
                .frame(width: 5, height: 56)
                .padding(.leading, 5)
                .frame(width: 24, height: 120, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { withAnimation(.snappy) { model.isPanelOpen = true } } }
        .accessibilityLabel("Show Side Panel")
    }

    @ViewBuilder private var page: some View {
        if let tab = model.selectedTab {
            TabPage(model: model, tab: tab, reader: tab.reader, coveredWidth: width == .regular && model.isPanelOpen ? 332 : 0)
                .id(tab.id)
        } else {
            Color(.systemBackground)
        }
    }
}

struct DoneButton: ToolbarContent {
    @Environment(\.dismiss) private var dismiss
    var body: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
    }
}

// MARK: - One tab

/// What a tab shows: a web page, an error, or the start page, with the page's questions on top.
private struct TabPage: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var tab: BrowserTab
    @ObservedObject var reader: ReaderMode
    /// How much of the left side is under the panel, so Capri's own pages can stay clear of it.
    let coveredWidth: CGFloat
    @State private var answerText = ""

    /// An alert can't appear over a sheet, so it waits until that is closed.
    private var dialog: PageDialog? { model.sheet == nil ? tab.dialogs.first : nil }
    private var signIn: SignInRequest? { model.sheet == nil && dialog == nil ? tab.signInRequests.first : nil }
    private var permission: PermissionRequest? {
        model.sheet == nil && dialog == nil && signIn == nil ? tab.permissionRequests.first : nil
    }
    @State private var userName = ""
    @State private var password = ""

    var body: some View {
        content
            .overlay(alignment: .top) {
                if tab.isLoading {
                    ProgressView(value: min(max(tab.estimatedProgress, 0), 1)).progressViewStyle(.linear)
                }
            }
            .alert(dialogTitle, isPresented: .constant(dialog != nil), presenting: dialog) { dialog in
                if case .prompt = dialog.kind { TextField("", text: $answerText) }
                Button("OK") { tab.answer(dialog, accepted: true, text: answerText, stopMore: false) }
                if dialog.kind != .alert {
                    Button("Cancel", role: .cancel) { tab.answer(dialog, accepted: false, text: "", stopMore: false) }
                }
                if dialog.isRepeated {
                    Button("Stop This Page's Dialogs") { tab.answer(dialog, accepted: false, text: "", stopMore: true) }
                }
            } message: { Text($0.message) }
            .onChange(of: dialog?.id, initial: true) {
                if case .prompt(let text)? = dialog?.kind { answerText = text } else { answerText = "" }
            }
            .alert(signIn.map { "Sign in to \($0.host)" } ?? "Sign in", isPresented: .constant(signIn != nil), presenting: signIn) { request in
                TextField("Name", text: $userName)
                    .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Password", text: $password).textContentType(.password)
                Button("Sign In") { tab.signIn(request, user: userName, password: password) }
                Button("Cancel", role: .cancel) { tab.declineSignIn(request) }
            } message: { Text($0.explanation) }
            .onChange(of: signIn?.id) { (userName, password) = ("", "") }
            .alert("Allow this website?", isPresented: .constant(permission != nil), presenting: permission) { request in
                Button("Allow Once") { tab.answer(request, allowed: true, remember: false) }
                if !model.isPrivate {
                    Button("Always Allow") { tab.answer(request, allowed: true, remember: true) }
                }
                Button("Don't Allow", role: .cancel) { tab.answer(request, allowed: false, remember: false) }
            } message: { Text("\($0.host) wants to \($0.phrase).") }
    }

    private var dialogTitle: String {
        guard let host = dialog?.host, !host.isEmpty else { return "This page says" }
        return "\(host) says"
    }

    @ViewBuilder private var content: some View {
        if let error = tab.loadError {
            ErrorScreen(error: error, tab: tab, coveredWidth: coveredWidth)
        } else if tab.isBlank || tab.internalPage != nil {
            StartScreen(model: model, page: tab.internalPage, coveredWidth: coveredWidth)
        } else {
            PageView(webView: tab.visibleWebView).ignoresSafeArea(edges: .horizontal)
        }
    }
}

/// Shows a tab's web view. Each tab keeps its own, so going back to a tab never reloads it.
private struct PageView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ container: UIView, context: Context) {
        guard webView.superview !== container else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        webView.frame = container.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(webView)
    }
}

private struct StartScreen: View {
    @ObservedObject var model: BrowserModel
    /// History or Bookmarks, in a tab that came from a Mac.
    let page: InternalPage?
    let coveredWidth: CGFloat

    var body: some View {
        VStack(spacing: 16) {
            Text("Capri")
                .font(.system(size: 56, weight: .light, design: .serif))
                .foregroundStyle(.primary.opacity(0.85))
            if model.isPrivate {
                Label("Private", systemImage: "hand.raised.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.purple)
                Text("Capri won't remember these pages. Cookies and website data are erased when you leave private browsing.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let page {
                Button("Show \(page.title)") { model.sheet = page == .history ? .history : .bookmarks }
                    .buttonStyle(.bordered)
            } else {
                Button { model.sheet = .address } label: { Label("Search or type an address", systemImage: "magnifyingglass") }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.leading, coveredWidth)
        .background {
            LinearGradient(colors: [(model.isPrivate ? Color.purple : .accentColor).opacity(0.14), .clear],
                           startPoint: .topTrailing, endPoint: .bottomLeading)
                .background(Color(.systemBackground))
                .ignoresSafeArea()
        }
    }
}

/// For certificate problems there is deliberately no way to continue to the site.
private struct ErrorScreen: View {
    let error: LoadError
    let tab: BrowserTab
    let coveredWidth: CGFloat

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: error.isCertificateProblem || error.insecureURL != nil ? "lock.trianglebadge.exclamationmark" : "exclamationmark.triangle")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(error.isCertificateProblem ? .red : .secondary)
            Text(error.title).font(.title3.weight(.semibold))
            Text(error.message).font(.subheadline).foregroundStyle(.secondary)
            HStack {
                Button(error.isCertificateProblem ? "Go Back to Safety" : "Go Back") { tab.dismissError() }
                if let url = error.insecureURL {
                    Button("Continue (Not Secure)") { tab.loadInsecurely(url) }
                } else if !error.isCertificateProblem {
                    if let text = error.searchText, let url = SettingsStore.shared.values.searchURL(for: text) {
                        Button("Search Instead") { tab.load(url) }
                    }
                    Button("Try Again") { tab.reload() }
                }
            }
            .buttonStyle(.bordered)
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: 520, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        .padding(.leading, coveredWidth)
        .background(Color(.systemBackground))
    }
}

// MARK: - Glass

extension View {
    /// Liquid Glass where the system has it, a frosted material before.
    @ViewBuilder func glassSurface(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
        #else
        background(.regularMaterial, in: shape)
        #endif
    }
}
