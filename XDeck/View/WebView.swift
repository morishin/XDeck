import SwiftUI
import WebKit
import AppKit

struct WebView: NSViewRepresentable {
    typealias NSViewType = WKWebView

    @Binding var isLoading: Bool
    @Binding var url: URL
    @Binding var alertMessage: String?
    @Binding var messageFromWebView: String?

    @AppStorage("pageZoom") var pageZoom: Double = 1

    // The column this is, unless it's the login page.
    var columnID: Int? = nil
    var refreshSwitch: Bool = false
    // A link from another app that this column is to show.
    var externalLink: URL? = nil
    var hideAds: Bool = false
    var configuration: WKWebViewConfiguration? = nil
    // The page is worth showing, or failed to load.
    var onReady: () -> Void = {}

    func makeNSView(context: Context) -> WKWebView {
        let webView: WKWebView
        if let configuration = configuration {
            webView = ColumnWebView(frame: .zero, configuration: configuration)
        } else {
            webView = ColumnWebView()
        }
        // Pretend Safari because 𝕏 bans the user agent of WebView
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Safari/605.1.15"
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        context.coordinator.setDarkMode(context.environment.colorScheme == .dark, on: webView, applyToCurrentPage: false)
        context.coordinator.setHideAds(hideAds, on: webView, applyToCurrentPage: false)
        if let columnID {
            ColumnRefresher.shared.attach(webView, url: url, to: columnID)
        }
        let request = URLRequest(url: url)
        webView.load(request)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        if url != context.coordinator.lastUrl {
            let request = URLRequest(url: url)
            context.coordinator.lastUrl = url
            if let columnID {
                ColumnRefresher.shared.attach(webView, url: url, to: columnID)
            }
            webView.load(request)
        }
        if refreshSwitch != context.coordinator.refreshSwitch {
            ColumnRefresher.shared.willLoadHome(webView)
            let request = URLRequest(url: url)
            webView.load(request)
            context.coordinator.refreshSwitch = refreshSwitch
        }
        let isDarkMode = context.environment.colorScheme == .dark
        if isDarkMode != context.coordinator.isDarkMode {
            context.coordinator.setDarkMode(isDarkMode, on: webView, applyToCurrentPage: true)
        }
        if hideAds != context.coordinator.hideAds {
            context.coordinator.setHideAds(hideAds, on: webView, applyToCurrentPage: true)
        }
        if externalLink != nil {
            // Taken after this view update, and only once however often the view is updated.
            DispatchQueue.main.async {
                if let link = ExternalLinks.shared.take() {
                    ExternalLinks.show(link, in: webView)
                }
            }
        }
        if webView.pageZoom != pageZoom {
            webView.pageZoom = CGFloat(pageZoom)
        }
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        ColumnRefresher.shared.detach(webView)
        webView.stopLoading()
        // The user content controller would otherwise keep the coordinator, and through it itself, alive.
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
    }

    func makeCoordinator() -> Coordinator {
        return Coordinator(owner: self)
    }
}

class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private let owner: WebView
    var lastUrl: URL
    var refreshSwitch: Bool
    private(set) var isDarkMode = false
    private var themeUserScript: WKUserScript?
    private(set) var hideAds = false
    private let hideAdsUserScript = WebViewConfigurations.hideAdsUserScript

    init(owner: WebView) {
        self.owner = owner
        self.lastUrl = owner.url
        self.refreshSwitch = false
        super.init()
        owner.configuration?.userContentController.add(self, name: WebViewConfigurations.handlerName)
        owner.configuration?.userContentController.add(self, name: WebViewConfigurations.horizontalScrollHandlerName)
        owner.configuration?.userContentController.add(self, name: WebViewConfigurations.readyHandlerName)
    }

    // Replaces the theme user script, so that later page loads use the current theme, and reloads an
    // X page to apply it right away if requested. Other sites follow the web view's appearance.
    func setDarkMode(_ isDarkMode: Bool, on webView: WKWebView, applyToCurrentPage: Bool) {
        self.isDarkMode = isDarkMode
        let script = WebViewConfigurations.themeUserScript(isDark: isDarkMode)
        replaceUserScript(themeUserScript, with: script, on: webView)
        themeUserScript = script
        if applyToCurrentPage, webView.url?.host == "x.com" {
            webView.evaluateJavaScript(WebViewConfigurations.themeScript(isDark: isDarkMode) + "\nlocation.reload();")
        }
    }

    private func replaceUserScript(_ old: WKUserScript?, with new: WKUserScript?, on webView: WKWebView) {
        let userContentController = webView.configuration.userContentController
        let otherUserScripts = userContentController.userScripts.filter { $0 !== old }
        userContentController.removeAllUserScripts()
        otherUserScripts.forEach(userContentController.addUserScript)
        if let new {
            userContentController.addUserScript(new)
        }
    }

    // Adds or removes the Hide Ads user script so that it follows the toggle on later page loads
    // (including reloads), and applies the change to the current page right away if requested.
    func setHideAds(_ hideAds: Bool, on webView: WKWebView, applyToCurrentPage: Bool) {
        self.hideAds = hideAds
        replaceUserScript(hideAdsUserScript, with: hideAds ? hideAdsUserScript : nil, on: webView)
        if applyToCurrentPage {
            webView.evaluateJavaScript(hideAds ? WebViewConfigurations.hideAds : WebViewConfigurations.showAds)
        }
    }

    // MARK: WKNavigationDelegate
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        owner.isLoading = true
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        owner.isLoading = false
        ColumnRefresher.shared.didLoad(webView, succeeded: true)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadingFailed(webView, with: error)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadingFailed(webView, with: error)
    }
    private func loadingFailed(_ webView: WKWebView, with error: Error) {
        owner.isLoading = false
        // A navigation replaced by another one hasn't failed.
        if (error as NSError).code != NSURLErrorCancelled {
            ColumnRefresher.shared.didLoad(webView, succeeded: false)
            owner.onReady()
        }
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if case .linkActivated = navigationAction.navigationType, let url = navigationAction.request.url {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // MARK: WKUIDelegate
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        owner.alertMessage = message
        print("🚨️ \(message)")
    }

    // Pages such as Sign in with Google open popups with window.open, which WebKit drops unless a
    // web view is returned for them.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        PopupWindow.open(configuration: configuration, windowFeatures: windowFeatures, over: webView.window)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let openPanel = NSOpenPanel()
        openPanel.canChooseFiles = true
        openPanel.canChooseDirectories = false
        openPanel.allowsMultipleSelection = parameters.allowsMultipleSelection
        openPanel.begin { response in
            if response == .OK {
                completionHandler(openPanel.urls)
            } else {
                completionHandler(nil)
            }
        }
    }

    // MARK: WKScriptMessageHandler
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        // A popup shares the column's scripts, but what its pages report (e.g. their theme color)
        // isn't about the column.
        if PopupWindow.isPopup(message.webView) { return }
        if message.name == WebViewConfigurations.horizontalScrollHandlerName {
            if let webView = message.webView as? ColumnWebView, let state = message.body as? [String: Bool] {
                webView.pageCanScrollLeft = state["left"] ?? false
                webView.pageCanScrollRight = state["right"] ?? false
            }
            return
        }
        if message.name == WebViewConfigurations.readyHandlerName {
            owner.onReady()
            return
        }
        guard message.name == WebViewConfigurations.handlerName else { return }
        if let text = message.body as? String,
           let post = try? JSONDecoder().decode(WebViewMessage.self, from: Data(text.utf8)), post.type == .openPost {
            if let url = URL(string: post.body), url.scheme == "https", url.host == "x.com" {
                NSWorkspace.shared.open(url)
            }
            return
        }
        print("[WKScriptMessage] \(message.body)")
        owner.messageFromWebView = message.body as? String
    }
}

// A window for a page that a column opens with window.open. Its web view is made from the
// configuration WebKit passes, which shares the opener's website data store, so a session that the
// popup signs in to is XDeck's. The window is kept until the page or the user closes it.
final class PopupWindow: NSObject, NSWindowDelegate, WKUIDelegate {
    private static var openWindows: [PopupWindow] = []

    private let webView: WKWebView
    private let window: NSWindow
    private var titleObservation: NSKeyValueObservation?

    static func open(configuration: WKWebViewConfiguration, windowFeatures: WKWindowFeatures, over parent: NSWindow?) -> WKWebView {
        let popup = PopupWindow(configuration: configuration, windowFeatures: windowFeatures, over: parent)
        openWindows.append(popup)
        return popup.webView
    }

    static func isPopup(_ webView: WKWebView?) -> Bool {
        openWindows.contains { $0.webView === webView }
    }

    private init(configuration: WKWebViewConfiguration, windowFeatures: WKWindowFeatures, over parent: NSWindow?) {
        let size = NSSize(
            width: windowFeatures.width.map { CGFloat($0.doubleValue) } ?? 500,
            height: windowFeatures.height.map { CGFloat($0.doubleValue) } ?? 600)
        webView = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: configuration)
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        super.init()
        webView.uiDelegate = self
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.delegate = self
        titleObservation = webView.observe(\.title) { [weak self] webView, _ in
            self?.window.title = webView.title ?? ""
        }
        if let parent {
            let frame = parent.frame
            window.setFrameOrigin(NSPoint(
                x: frame.midX - window.frame.width / 2, y: frame.midY - window.frame.height / 2))
        } else {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: WKUIDelegate
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        PopupWindow.open(configuration: configuration, windowFeatures: windowFeatures, over: window)
    }

    // The page called window.close().
    func webViewDidClose(_ webView: WKWebView) {
        window.close()
    }

    // MARK: NSWindowDelegate
    func windowWillClose(_ notification: Notification) {
        titleObservation = nil
        webView.stopLoading()
        webView.uiDelegate = nil
        // Released once the window is done closing.
        DispatchQueue.main.async {
            Self.openWindows.removeAll { $0 === self }
        }
    }
}
