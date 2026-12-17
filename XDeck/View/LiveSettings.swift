import SwiftUI
import AppKit

/// The settings that apply without a restart: the saved ones or, while they're being edited, a
/// preview of the edited ones.
@MainActor
final class LiveSettings: ObservableObject {
    static let shared = LiveSettings()

    // Widths outside this range aren't previewed: they're most likely still being typed, and very
    // large ones would mean enormous web views.
    private static let previewWidths = 100...2000

    @Published private(set) var theme: AppConfig.Theme
    @Published private(set) var columnWidth: Int?
    @Published private(set) var hideAds: Bool
    // The order the running columns are shown in, as indices into those XDeck started with.
    @Published private(set) var columnOrder: [Int]
    // Seconds between refreshes for each column XDeck started with, 0 for never.
    @Published private(set) var refreshIntervals: [Int]
    private let runningColumns: [AppConfig.ColumnContent]

    private init() {
        let config = try? AppConfig.launch.get()
        theme = config?.theme ?? .system
        columnWidth = config?.columnWidth
        hideAds = config?.isHidingAds ?? false
        runningColumns = config?.columnContents ?? []
        columnOrder = Array(runningColumns.indices)
        refreshIntervals = config?.columns.map { RefreshInterval.effective($0.refreshInterval, for: $0.type) } ?? []
    }

    /// Where a running column is in `draft`, or nil if it was removed or changed there.
    func position(ofRunningColumn id: Int, in draft: SettingsDraft) -> Int? {
        // Match equal columns in order, just as columnOrder does, even if an unrelated
        // column was added or removed on disk. Don't guess which duplicate was removed.
        let content = runningColumns[id]
        let running = runningColumns.indices.filter { runningColumns[$0] == content }
        let contents = draft.columnContents
        let saved = contents.indices.filter { contents[$0] == content }
        guard running.count == saved.count, let index = running.firstIndex(of: id) else { return nil }
        return saved[index]
    }

    func setRefreshInterval(_ interval: Int, forRunningColumn id: Int) {
        refreshIntervals[id] = interval
    }

    func apply(_ draft: SettingsDraft, isSaved: Bool = false) {
        if theme != draft.theme {
            theme = draft.theme
            // The web views take their theme from this too.
            NSApplication.shared.appearance = theme.appearance
        }
        if hideAds != draft.hideAds {
            hideAds = draft.hideAds
        }
        // Added, removed or changed columns show up after a restart.
        if let order = draft.columnOrder(of: runningColumns) {
            if columnOrder != order {
                columnOrder = order
            }
            var intervals = refreshIntervals
            for (column, id) in zip(draft.columns, order) {
                intervals[id] = RefreshInterval.effective(column.refreshInterval, for: column.type)
            }
            if refreshIntervals != intervals {
                refreshIntervals = intervals
            }
        }
        let width = draft.fixedColumnWidth
        let isShown = !draft.isColumnWidthFixed || width.map { isSaved ? $0 > 0 : Self.previewWidths.contains($0) } == true
        if isShown && columnWidth != width {
            columnWidth = width
        }
    }
}

extension AppConfig.Theme {
    /// nil follows the system.
    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}
