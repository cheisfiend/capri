import Foundation

/// A group of visits on the History page.
struct HistorySection: Identifiable, Sendable {
    enum Kind: Hashable, Sendable {
        case today, yesterday, day(Date), month(Date)

        /// Month groups list several days, so their rows show the date too.
        var showsDate: Bool {
            if case .month = self { return true }
            return false
        }
    }

    let kind: Kind
    var entries: [HistoryEntry]

    var id: Kind { kind }

    var title: String {
        switch kind {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .day(let date): date.formatted(.dateTime.weekday(.wide).month(.wide).day())
        case .month(let date): date.formatted(.dateTime.month(.wide).year())
        }
    }

    /// Today, Yesterday, each earlier day of the past week, then whole months.
    static func kind(for date: Date, now: Date = .now, calendar: Calendar = .current) -> Kind {
        if calendar.isDateInToday(date) { return .today }
        if calendar.isDateInYesterday(date) { return .yesterday }
        let startOfToday = calendar.startOfDay(for: now)
        if let weekAgo = calendar.date(byAdding: .day, value: -6, to: startOfToday), date >= weekAgo {
            return .day(calendar.startOfDay(for: date))
        }
        let month = calendar.dateInterval(of: .month, for: date)?.start ?? date
        return .month(month)
    }

    /// Groups entries (newest first) into sections, keeping their order.
    static func group(_ entries: [HistoryEntry]) -> [HistorySection] {
        var sections: [HistorySection] = []
        for entry in entries {
            let kind = kind(for: entry.visitedAt)
            if sections.last?.kind == kind {
                sections[sections.count - 1].entries.append(entry)
            } else {
                sections.append(HistorySection(kind: kind, entries: [entry]))
            }
        }
        return sections
    }
}
