import Foundation
#if os(macOS)
import Security
#endif

/// What this copy of Capri was signed to do. Some features need a permission that Apple only gives
/// to an app signed with a developer account, and asking for them without it can end the app.
enum AppCapabilities {

    /// The iCloud container to sync with, or nil in a build that isn't set up for iCloud.
    /// See docs/ICLOUD.md.
    static let iCloudContainer: String? = {
        guard let name = Bundle.main.object(forInfoDictionaryKey: "CapriCloudContainer") as? String,
              name.hasPrefix("iCloud.") else { return nil }
        #if os(macOS)
        let granted = entitlement("com.apple.developer.icloud-container-identifiers") as? [String] ?? []
        return granted.contains(name) ? name : nil
        #else
        return name
        #endif
    }()

    /// Whether websites can use passkeys and security keys in this build.
    static let passkeys: Bool = {
        #if os(macOS)
        return entitlement("com.apple.developer.web-browser.public-key-credential") as? Bool == true
        #else
        // iOS has no way to look, so the build says so itself.
        return Bundle.main.object(forInfoDictionaryKey: "CapriHasBrowserEntitlement") as? String == "YES"
        #endif
    }()

    #if os(macOS)
    private static func entitlement(_ name: String) -> Any? {
        guard let task = SecTaskCreateFromSelf(nil) else { return nil }
        return SecTaskCopyValueForEntitlement(task, name as CFString, nil)
    }
    #endif
}
