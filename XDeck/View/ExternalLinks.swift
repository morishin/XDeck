import SwiftUI
import WebKit

/// X links handed to XDeck by other apps, waiting to be shown in the leftmost X column.
@MainActor
final class ExternalLinks: ObservableObject {
    static let shared = ExternalLinks()

    @Published private(set) var pending: URL?

    func open(_ urls: [URL]) {
        if let url = urls.compactMap(Self.xURL(from:)).last {
            pending = url
        }
    }

    func take() -> URL? {
        defer { pending = nil }
        return pending
    }

    // Takes web links, and the same links with the xdeck scheme for apps that route links by scheme.
    // Only X is opened, always on x.com, where the columns are logged in.
    private static func xURL(from url: URL) -> URL? {
        let hosts = ["x.com", "www.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com"]
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              ["http", "https", "xdeck"].contains(components.scheme?.lowercased()),
              hosts.contains(components.host?.lowercased() ?? "")
        else { return nil }
        components.scheme = "https"
        components.host = "x.com"
        components.port = nil
        components.user = nil
        components.password = nil
        if components.path.isEmpty { components.path = "/" }
        return components.url
    }

    /// Shows a page as if a link inside X had been followed, so that going back returns to where the
    /// column was. If X isn't running in the web view, the page is loaded instead.
    static func show(_ url: URL, in webView: WKWebView) {
        // Bring the column into view if the columns are scrolled away from it.
        webView.scrollToVisible(webView.bounds)

        let path = String(url.absoluteString.dropFirst("https://x.com".count))
        // The link to Home is there only once X has rendered. Before that (say, on the splash screen
        // while XDeck is launching) nothing would react to the new address, so the page is loaded.
        let script = """
            if (location.host !== 'x.com' || !document.querySelector("a[href='/home']")) return false;
            // The state X's router gives the pages it opens itself. Without fromApp, the back button on
            // X goes to Home instead of going back.
            const key = Math.random().toString(36).slice(2, 8);
            history.pushState({ key, state: { fromApp: true, previousPath: location.pathname } }, '', path);
            dispatchEvent(new PopStateEvent('popstate', { state: history.state }));
            return true;
            """
        webView.callAsyncJavaScript(script, arguments: ["path": path], in: nil, in: .page) { result in
            if case .success(let value) = result, value as? Bool == true { return }
            webView.load(URLRequest(url: url))
        }
    }
}
