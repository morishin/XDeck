import SwiftUI
import WebKit

/// How often a column refreshes, in seconds.
enum RefreshInterval {
    static let never = 0
    static let choices = [never, 30, 60, 120, 300, 900, 1800, 3600]
    // Shorter ones can only come from settings.json.
    private static let shortest = 15

    /// The interval to use for a column's setting. Without one, the timelines refresh often, and
    /// what's rarely new, or could be any website, doesn't refresh by itself.
    static func effective(_ setting: Int?, for type: AppConfig.Column.ColumnType) -> Int {
        guard let setting else {
            switch type {
            case .forYou, .following: return 60
            case .notifications: return 300
            case .profile, .custom: return never
            }
        }
        return setting <= never ? never : max(setting, shortest)
    }

    static func title(_ interval: Int) -> String {
        if interval == never { return "Never" }
        let (count, unit) = parts(interval)
        return count == 1 ? "Every \(unit)" : "Every \(count) \(unit)s"
    }

    static func shortTitle(_ interval: Int) -> String {
        let (count, unit) = parts(interval)
        return "\(count) \(["second": "sec", "minute": "min", "hour": "hr"][unit] ?? unit)"
    }

    private static func parts(_ interval: Int) -> (count: Int, unit: String) {
        if interval % 3600 == 0 { return (interval / 3600, "hour") }
        if interval % 60 == 0 { return (interval / 60, "minute") }
        return (interval, "second")
    }
}

/// Refreshes the columns by themselves, each at its own interval, but only while nobody would notice
/// losing anything: a column that's due waits until it's back at the top of its own page and left alone.
///
/// A single timer serves all columns. It stops while the window can't be seen, and columns that came
/// due in the meantime refresh one after another once it can.
@MainActor
final class ColumnRefresher {
    static let shared = ColumnRefresher()

    /// Why a column that's due is waiting, as reported by the page.
    enum Hold: String {
        case scrolled, active, away, writing, dialog, playing, offline
    }

    enum Phase: Equatable {
        /// How much of the interval has passed, from 0 to 1.
        case counting(Double)
        case refreshing
        case held(Hold)
    }

    // Observed by the column's own control only, so that the countdown doesn't update the columns.
    final class Column: ObservableObject {
        fileprivate let id: Int
        @Published fileprivate(set) var phase = Phase.counting(0)
        fileprivate weak var webView: WKWebView?
        fileprivate var url: URL?
        // Where loading `url` led to, as other sites may redirect.
        fileprivate var landedURL: URL?
        fileprivate var isLoadingHome = false
        fileprivate var isChecking = false
        fileprivate var lastRefresh = Date()

        fileprivate init(id: Int) {
            self.id = id
        }

        fileprivate func setPhase(_ phase: Phase) {
            if self.phase != phase { self.phase = phase }
        }
    }

    private static let tickInterval: TimeInterval = 5
    // Keeps columns that are due together from refreshing at once.
    private static let minimumGap: TimeInterval = 2
    // The countdown moves in this many steps, to redraw it only when it visibly changes.
    private static let countdownSteps = 12.0

    private var columns: [Int: Column] = [:]
    private var timer: Timer?
    private var lastStart = Date.distantPast
    private var observations: [Any] = []

    private init() {
        observations.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { ColumnRefresher.shared.updateTimer() }
        })
        // Sent before the value changes.
        observations.append(LiveSettings.shared.$refreshIntervals.receive(on: DispatchQueue.main).sink { _ in
            MainActor.assumeIsolated {
                ColumnRefresher.shared.updateTimer()
                ColumnRefresher.shared.tick()
            }
        })
    }

    func column(_ id: Int) -> Column {
        if let column = columns[id] { return column }
        let column = Column(id: id)
        columns[id] = column
        return column
    }

    // MARK: What the web views report

    /// `webView` shows column `id`, and is about to load its page.
    func attach(_ webView: WKWebView, url: URL, to id: Int) {
        let column = column(id)
        column.webView = webView
        column.url = url
        column.landedURL = nil
        column.isLoadingHome = true
        column.isChecking = false
        column.lastRefresh = Date()
        column.setPhase(.counting(0))
    }

    func detach(_ webView: WKWebView) {
        // A new web view may already have taken over the column.
        column(showing: webView)?.webView = nil
        updateTimer()
    }

    /// The column's own page is being loaded again.
    func willLoadHome(_ webView: WKWebView) {
        column(showing: webView)?.isLoadingHome = true
    }

    /// Any page load counts as a refresh. One that failed is tried again an interval later.
    func didLoad(_ webView: WKWebView, succeeded: Bool) {
        guard let column = column(showing: webView) else { return }
        if succeeded, column.isLoadingHome {
            column.isLoadingHome = false
            column.landedURL = webView.url
        }
        finish(column)
    }

    private func column(showing webView: WKWebView) -> Column? {
        columns.values.first { $0.webView === webView }
    }

    private func finish(_ column: Column) {
        column.lastRefresh = Date()
        column.setPhase(.counting(0))
    }

    // MARK: Schedule

    private func interval(of id: Int) -> TimeInterval? {
        let intervals = LiveSettings.shared.refreshIntervals
        guard intervals.indices.contains(id), intervals[id] != RefreshInterval.never else { return nil }
        return TimeInterval(intervals[id])
    }

    /// Runs the timer only while a column that refreshes can be seen.
    func updateTimer() {
        let isNeeded = columns.contains { id, column in
            interval(of: id) != nil && column.webView?.window?.occlusionState.contains(.visible) == true
        }
        if !isNeeded {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { _ in
                MainActor.assumeIsolated { ColumnRefresher.shared.tick() }
            }
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    private func tick() {
        guard timer != nil else { return }
        var due: [(column: Column, overdue: TimeInterval)] = []
        for (id, column) in columns {
            guard column.phase != .refreshing, !column.isChecking, let webView = column.webView, !webView.isLoading
            else { continue }
            guard let interval = interval(of: id) else {
                column.setPhase(.counting(0))
                continue
            }
            let elapsed = Date().timeIntervalSince(column.lastRefresh)
            if elapsed >= interval {
                due.append((column, elapsed - interval))
            } else {
                let step = (max(elapsed, 0) / interval * Self.countdownSteps).rounded(.down)
                column.setPhase(.counting(step / Self.countdownSteps))
            }
        }
        // Each column is checked on its own, so that a page that hangs doesn't hold up the others.
        for (column, _) in due.sorted(by: { $0.overdue > $1.overdue }) {
            column.isChecking = true
            Task { await refreshIfUnnoticed(column) }
        }
    }

    // MARK: Refreshing

    // An interval can change or the window can disappear while WebKit is answering.
    private func isDue(_ column: Column) -> Bool {
        guard let interval = interval(of: column.id),
              column.webView?.window?.occlusionState.contains(.visible) == true else { return false }
        return Date().timeIntervalSince(column.lastRefresh) >= interval
    }

    private func refreshIfUnnoticed(_ column: Column) async {
        guard let webView = column.webView else { return }
        let answer = await run(Self.checkPage, in: column, force: false)
        guard column.webView === webView else { return }
        column.isChecking = false
        // A refresh or a page load may have started in the meantime.
        guard column.phase != .refreshing, !webView.isLoading, isDue(column) else { return }
        if let hold = answer.flatMap(Hold.init(rawValue:)) {
            column.setPhase(.held(hold))
            return
        }
        // If another column just went first, this one gets its turn on a later tick.
        guard Date().timeIntervalSince(lastStart) >= Self.minimumGap else { return }
        await refresh(column, force: false)
    }

    /// Refreshes a column because the user asked for it, wherever the page is.
    func refreshNow(_ id: Int) {
        let column = column(id)
        guard column.phase != .refreshing else { return }
        Task { await refresh(column, force: true) }
    }

    // X can fetch new posts by itself, which is far lighter than loading the page again and doesn't
    // make it flash. Anything else is loaded again.
    private func refresh(_ column: Column, force: Bool) async {
        guard let webView = column.webView, let url = column.url else { return }
        lastStart = Date()
        column.setPhase(.refreshing)
        let answer = await run(Self.refreshInPage, in: column, force: force)
        // Done already if the page was loaded meanwhile.
        guard column.webView === webView, column.phase == .refreshing, !webView.isLoading else { return }
        if answer == "refreshed" {
            finish(column)
        } else if !force && !isDue(column) {
            // Keep the original start time so a hidden window catches up when shown.
            column.setPhase(.counting(0))
        } else if let hold = answer.flatMap(Hold.init(rawValue:)) {
            column.setPhase(.held(hold))
        } else {
            column.isLoadingHome = true
            webView.load(URLRequest(url: url))
        }
    }

    /// Runs a script that answers with a string. nil means the page can't run any, as after a crash.
    private func run(_ script: String, in column: Column, force: Bool) async -> String? {
        guard let webView = column.webView, let url = column.landedURL ?? column.url else { return nil }
        // X changes the address by itself while it starts, so there the column's own URL is compared.
        let home = (url.host() == "x.com" ? column.url : url) ?? url
        return try? await webView.callAsyncJavaScript(
            Self.pageFunctions + script, arguments: ["home": home.absoluteString, "force": force],
            in: nil, contentWorld: WebViewConfigurations.refreshWorld) as? String
    }

    // MARK: Scripts

    // `hold` returns a `Hold`, or null if the page can be refreshed.
    private static let pageFunctions = """
        const isXHost = (host) => /(^|\\.)(x|twitter)\\.com$/.test(host);
        const isX = isXHost(location.hostname);
        const pathOf = (url) => isX ? (url.pathname.replace(/\\/+$/, '') || '/home') : url.pathname;
        const samePage = (url) => {
          if (url.origin !== location.origin && !(isX && isXHost(url.hostname))) return false;
          return pathOf(url) === pathOf(location) && url.search === location.search && url.hash === location.hash;
        };
        const isShown = (element) => element.getClientRects().length > 0;
        const isWriting = () => [...document.querySelectorAll('input, textarea, [contenteditable]:not([contenteditable="false"])')]
          .some((field) => {
            if (!isShown(field)) return false;
            if (field.isContentEditable) return field.textContent.trim() !== '';
            if (['checkbox', 'radio', 'button', 'submit', 'range', 'color', 'image', 'reset'].includes(field.type)) return false;
            return field.value !== field.defaultValue || (field === document.activeElement && field.value !== '');
          });
        const hold = () => {
          if (location.protocol === 'about:') return null;
          if (!navigator.onLine) return 'offline';
          if (force) return null;
          if (!samePage(new URL(home))) return 'away';
          if ([...document.querySelectorAll('[role="dialog"], [aria-modal="true"], [role="menu"], dialog[open]')].some(isShown)) return 'dialog';
          if (isWriting()) return 'writing';
          if ([...document.querySelectorAll('video, audio')].some((media) => !media.paused && !media.muted && media.volume > 0)) return 'playing';
          if (scrollY > 50 || [...scrolledElements].some((element) => element.scrollTop > 50 && isShown(element))) return 'scrolled';
          if (Date.now() - (globalThis.lastInput ?? 0) < 20000) return 'active';
          return null;
        };

        """

    // Let WebKit deliver pending scroll events before checking panels inside the page.
    // Offscreen columns may not get an animation frame.
    private static let checkPage = """
        await new Promise((resolve) => {
          const frame = requestAnimationFrame(() => { clearTimeout(timeout); resolve(); });
          const timeout = setTimeout(() => { cancelAnimationFrame(frame); resolve(); }, 100);
        });
        return hold();
        """

    // Clicking the current page's link in X's navigation while at the top makes X fetch what's new.
    // Whether it did shows in its requests. Pages without such a link, like lists, are loaded again.
    private static let refreshInPage = """
        const reason = hold();
        if (reason) return reason;
        if (!isX || !samePage(new URL(home))) return 'reload';
        const link = [...document.querySelectorAll('nav a[href], header a[href]')].find((link) =>
          link.getAttribute('role') !== 'tab' && link.origin === location.origin && samePage(link));
        if (!link) return 'reload';
        const inputBeforeClick = globalThis.lastInput;
        scrollTo(0, 0);
        const isFetching = new Promise((resolve) => {
          const observer = new PerformanceObserver((list) => {
            if (list.getEntries().some((entry) => /\\/(i\\/api|graphql)\\/.*(timeline|tweets|notifications)/i.test(entry.name))) finish(true);
          });
          const timeout = setTimeout(() => finish(false), 8000);
          const finish = (result) => {
            observer.disconnect();
            clearTimeout(timeout);
            resolve(result);
          };
          observer.observe({ type: 'resource' });
        });
        // If X doesn't handle the click, following the link would open it in the browser.
        const keepLink = (event) => event.preventDefault();
        addEventListener('click', keepLink);
        link.click();
        removeEventListener('click', keepLink);
        if (await isFetching) return 'refreshed';
        // Even Refresh Now shouldn't discard input made while waiting for X.
        if (globalThis.lastInput !== inputBeforeClick) return 'active';
        return hold() ?? 'reload';
        """
}
