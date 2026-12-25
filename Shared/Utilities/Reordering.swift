import Foundation

extension Array {
    /// Moves the elements at `source` so they sit together before the element now at
    /// `destination`, the way a list's drag and drop reports it. SwiftUI has the same method,
    /// but the shared code doesn't depend on SwiftUI.
    mutating func reorder(fromOffsets source: IndexSet, toOffset destination: Int) {
        let source = source.filter { indices.contains($0) }
        let moving = source.map { self[$0] }
        let target = Swift.min(Swift.max(destination, 0), count) - source.filter { $0 < destination }.count
        for index in source.reversed() { remove(at: index) }
        insert(contentsOf: moving, at: target)
    }
}
