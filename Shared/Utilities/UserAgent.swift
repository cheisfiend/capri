import Foundation

/// How Capri introduces itself to websites: as the Safari that has the same WebKit, so sites
/// serve what they would serve there.
enum UserAgent {

    /// What WebKit adds to the end of its own user agent.
    static var applicationName: String {
        #if os(macOS)
        applicationName(safari: installedSafariVersion, system: ProcessInfo.processInfo.operatingSystemVersion)
        #else
        "Version/\(version(safari: nil, system: ProcessInfo.processInfo.operatingSystemVersion)) Mobile/15E148 Safari/604.1"
        #endif
    }

    static func applicationName(safari: String?, system: OperatingSystemVersion) -> String {
        "Version/\(version(safari: safari, system: system)) Safari/605.1.15"
    }

    /// Safari's version as it puts it: major and minor, such as `26.1`.
    static func version(safari: String?, system: OperatingSystemVersion) -> String {
        let parts = (safari ?? "").split(separator: ".").prefix(2).compactMap { Int($0) }
        if let major = parts.first, major >= 17 { return "\(major).\(parts.dropFirst().first ?? 0)" }
        #if os(macOS)
        // Each system came with the Safari of the same year. From 26 on, the numbers are the same.
        switch system.majorVersion {
        case ...14: return "17.\(min(system.minorVersion, 6))"
        case 15...25: return "18.\(min(system.minorVersion, 6))"
        default: break
        }
        #endif
        return "\(system.majorVersion).\(system.minorVersion)"
    }

    #if os(macOS)
    /// A Safari update brings its WebKit to older systems too, so its version says more than the system's.
    private static let installedSafariVersion: String? = {
        let info = NSDictionary(contentsOf: URL(fileURLWithPath: "/Applications/Safari.app/Contents/Info.plist"))
        return info?["CFBundleShortVersionString"] as? String
    }()
    #endif
}
