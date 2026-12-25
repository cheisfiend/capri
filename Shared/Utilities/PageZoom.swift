import Foundation

/// The zoom levels ⌘+ and ⌘- step through, the same ones as other browsers.
enum PageZoom {
    static let levels = [0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    static func level(above zoom: Double) -> Double {
        levels.first { $0 > zoom + 0.001 } ?? levels.last!
    }

    static func level(below zoom: Double) -> Double {
        levels.last { $0 < zoom - 0.001 } ?? levels.first!
    }

    /// "125%"
    static func label(_ zoom: Double) -> String { "\(Int((zoom * 100).rounded()))%" }
}

/// Zoom levels chosen in one private window, by site. Never saved.
@MainActor
final class PrivateZoom {
    var levels: [String: Double] = [:]
}
