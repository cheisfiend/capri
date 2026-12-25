import Foundation

/// WebKit features that need a newer system, for settings that only work where they exist.
///
/// Two things have to hold: the system Capri runs on has the feature (`#available`), and the
/// Xcode that built Capri knew about it (`#if compiler`). Swift 6.0.3 comes with Xcode 16.2,
/// 6.2 with Xcode 26 and 6.4 with Xcode 27. The checks here match the ones where each feature
/// is used.
enum WebFeatures {
    /// HTTPS-Only: upgrading pages to https, and warning before falling back to http.
    static var httpsOnly: Bool {
        #if compiler(>=6.0.3)
        if #available(macOS 15.2, iOS 18.2, *) { return true }
        #endif
        return false
    }

    /// Pages without the JavaScript JIT and with extra memory protection.
    static var enhancedSecurity: Bool {
        #if compiler(>=6.4)
        if #available(macOS 26.4, iOS 26.4, *) { return true }
        #endif
        return false
    }

    /// WebKit sending the `Sec-GPC` header itself. Without it, only page scripts are told.
    static var globalPrivacyControlHeader: Bool {
        #if compiler(>=6.4)
        if #available(macOS 27.0, iOS 27.0, *) { return true }
        #endif
        return false
    }
}
