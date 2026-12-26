import AppKit

/// A plain window with a page's HTML source. It can be searched (⌘F), copied and printed.
@MainActor
final class SourceWindow: NSObject, NSWindowDelegate {

    private static var open: Set<SourceWindow> = []
    private let window: NSWindow
    /// The private window the page is in. Its source goes away with it.
    private weak var privateOwner: BrowserWindowState?

    static func show(_ source: String, title: String, from owner: BrowserWindowState) {
        // The private window may have closed while the source was loading.
        guard !owner.isPrivate || !owner.isClosed else { return }
        let source = SourceWindow(source, title: owner.isPrivate ? "\(title) (Private)" : title)
        source.privateOwner = owner.isPrivate ? owner : nil
        open.insert(source)
        source.window.makeKeyAndOrderFront(nil)
    }

    /// Closes the source windows of a private window that is closing.
    static func closeAll(from owner: BrowserWindowState) {
        open.filter { $0.privateOwner === owner }.forEach { $0.window.close() }
    }

    private init(_ source: String, title: String) {
        let scrollView = NSTextView.scrollableTextView()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 640),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        if let textView = scrollView.documentView as? NSTextView {
            textView.isRichText = false
            textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            textView.string = source
            textView.isEditable = false
            textView.usesFindBar = true
            textView.isIncrementalSearchingEnabled = true
            textView.textContainerInset = NSSize(width: 10, height: 10)
        }
        window.title = title
        window.contentView = scrollView
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.delegate = self
        window.center()
    }

    func windowWillClose(_ notification: Notification) {
        Self.open.remove(self)
    }
}
