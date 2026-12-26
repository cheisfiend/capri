import SwiftUI

/// The full History page: every visit grouped by day (and by month further back),
/// searchable, with entries that open, copy or delete, and a Clear History menu.
struct HistoryPage: View {
    let open: (URL) -> Void
    let openInNewTab: (URL) -> Void

    @ObservedObject private var history = HistoryStore.shared
    @State private var query = ""
    @State private var pendingClear: ClearRange?
    @State private var hoveredID: HistoryEntry.ID?

    var body: some View {
        let sections = HistorySection.group(history.search(query))

        InternalPageScaffold(title: "History", symbolName: "clock") {
            PageSearchField(prompt: "Search History", text: $query)
            Menu("Clear History…") {
                ForEach(ClearRange.allCases) { range in
                    Button(range.title) { pendingClear = range }
                }
            }
            .menuStyle(.button)
            .fixedSize()
            .disabled(history.entries.isEmpty)
        } content: {
            if sections.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(sections) { section in
                            Section {
                                ForEach(section.entries) { entry in
                                    row(for: entry)
                                }
                            } header: {
                                sectionHeader(section)
                            }
                        }
                    }
                    .frame(maxWidth: 820)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 40)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .confirmationDialog(
            pendingClear?.confirmationTitle ?? "",
            isPresented: Binding(get: { pendingClear != nil }, set: { if !$0 { pendingClear = nil } }),
            titleVisibility: .visible,
            presenting: pendingClear
        ) { range in
            Button("Clear History", role: .destructive) {
                BrowsingData.clearHistory(since: range.startDate)
            }
        } message: { _ in
            Text("This removes the pages from History and Recently Closed. It can't be undone.")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: query.isEmpty ? "clock" : "magnifyingglass")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            Text(query.isEmpty ? "No History Yet" : "No Results")
                .font(.title3.weight(.medium))
            Text(query.isEmpty ? "Pages you visit will appear here." : "No pages match “\(query)”.")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sectionHeader(_ section: HistorySection) -> some View {
        HStack {
            Text(section.title)
                .font(.system(size: 13, weight: .semibold))
            Spacer()
            Text("\(section.entries.count) \(section.entries.count == 1 ? "page" : "pages")")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10)
        .padding(.top, 18)
        .padding(.bottom, 6)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func row(for entry: HistoryEntry) -> some View {
        HStack(spacing: 12) {
            Text(entry.visitedAt, format: section(for: entry).showsDate ? .dateTime.month(.abbreviated).day().hour().minute() : .dateTime.hour().minute())
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: section(for: entry).showsDate ? 110 : 64, alignment: .leading)

            FaviconView(url: entry.url)

            Text(entry.displayTitle)
                .font(.system(size: 13))
                .lineLimit(1)

            Text(AddressResolver.displayString(for: entry.url))
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 8)

            if hoveredID == entry.id {
                Button {
                    BrowsingData.removeVisits([entry.id])
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Remove from History")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(hoveredID == entry.id ? 0.05 : 0))
        )
        .contentShape(Rectangle())
        .onHover { hoveredID = $0 ? entry.id : (hoveredID == entry.id ? nil : hoveredID) }
        .onTapGesture { open(entry.url) }
        .contextMenu {
            Button("Open") { open(entry.url) }
            Button("Open in New Tab") { openInNewTab(entry.url) }
            Divider()
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.url.absoluteString, forType: .string)
            }
            Divider()
            Button("Remove from History", role: .destructive) { BrowsingData.removeVisits([entry.id]) }
        }
        .help(entry.url.absoluteString)
    }

    private func section(for entry: HistoryEntry) -> HistorySection.Kind {
        HistorySection.kind(for: entry.visitedAt)
    }
}

/// A group of visits on the History page.
struct HistorySection: Identifiable {
    enum Kind: Hashable {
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

/// How much history Clear History removes.
enum ClearRange: String, CaseIterable, Identifiable {
    case lastHour, today, todayAndYesterday, all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lastHour: "The Last Hour"
        case .today: "Today"
        case .todayAndYesterday: "Today and Yesterday"
        case .all: "All History"
        }
    }

    var confirmationTitle: String {
        switch self {
        case .lastHour: "Clear history from the last hour?"
        case .today: "Clear today's history?"
        case .todayAndYesterday: "Clear history from today and yesterday?"
        case .all: "Clear all history?"
        }
    }

    var startDate: Date? {
        let calendar = Calendar.current
        switch self {
        case .lastHour: return Date.now.addingTimeInterval(-3600)
        case .today: return calendar.startOfDay(for: .now)
        case .todayAndYesterday: return calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: .now))
        case .all: return nil
        }
    }
}
