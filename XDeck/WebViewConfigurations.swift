import Foundation
import WebKit

struct WebViewConfigurations {
    enum OnLoadScript {
        case global
        case findUserName
        case findThemeColor
        case clickForYouTab
        case hidePostArea
        case clickFollowingTab
        case hideSideHeader
        case hideBottomBar
        case detectMediaOverlay(columnID: Int)
        /// `homeTab` is the index of the tab a Home column switches to.
        case reportColumnReady(homeTab: Int?)
        case reportLoginForm

        var scriptContent: String {
            switch self {
            case .global: return WebViewConfigurations.global
            case .findUserName: return WebViewConfigurations.findUserName
            case .findThemeColor: return WebViewConfigurations.findThemeColor
            case .clickForYouTab: return WebViewConfigurations.clickForYouTab
            case .hidePostArea: return WebViewConfigurations.hidePostArea
            case .clickFollowingTab: return WebViewConfigurations.clickFollowingTab
            case .hideSideHeader: return WebViewConfigurations.hideSideHeader
            case .hideBottomBar: return WebViewConfigurations.hideBottomBar
            case .detectMediaOverlay(let columnID): return WebViewConfigurations.detectMediaOverlay(columnID: columnID)
            case .reportColumnReady(let homeTab): return WebViewConfigurations.reportColumnReady(homeTab: homeTab)
            case .reportLoginForm: return WebViewConfigurations.reportLoginForm
            }
        }

        var runAfterLoad: Bool {
            switch self {
            case .findUserName, .findThemeColor, .clickForYouTab, .clickFollowingTab, .hideSideHeader, .hideBottomBar, .hidePostArea:
                return true
            case .global, .detectMediaOverlay, .reportColumnReady, .reportLoginForm:
                return false
            }
        }
    }

    static let handlerName = "handler";
    static let horizontalScrollHandlerName = "horizontalScroll"
    static let readyHandlerName = "ready"
    private static let videoAutoplay = (try? AppConfig.launch.get())?.videoAutoplay ?? true

    static func makeConfiguration(onLoadScripts: [OnLoadScript], rules: [AppConfig.Rule] = []) -> WKWebViewConfiguration {
        let script = [
            onLoadScripts.filter({ !$0.runAfterLoad }).map(\.scriptContent).joined(separator: "\n"),
            wrapOnLoad(contents: onLoadScripts.filter({ $0.runAfterLoad }).map(\.scriptContent)),
        ].joined(separator: "\n")
        let configuration = WKWebViewConfiguration()
        if !videoAutoplay {
            configuration.mediaTypesRequiringUserActionForPlayback = .all
        }
        let userContentController = WKUserContentController()
        configuration.userContentController = userContentController
        let userScript = WKUserScript(
            source: script,
            injectionTime: .atDocumentStart, forMainFrameOnly: true)
        userContentController.addUserScript(userScript)
        userContentController.addUserScript(
            WKUserScript(source: reportHorizontalScroll, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        userContentController.addUserScript(trackInput)
        rules.flatMap(userScripts(for:)).forEach(userContentController.addUserScript)
        return configuration
    }

    // Reports once the page is worth showing, to take down the cover shown while XDeck starts. On X,
    // that's when posts (or notifications) have stayed on screen for a moment, or when a page has had
    // other content for longer, as a timeline can be empty. That takes longer still while there's a
    // progress bar, which may be loading posts but which the post area on Home always has. Other sites
    // are ready once loaded.
    private static func reportColumnReady(homeTab: Int?) -> String {
        // Without the tabs, there's no switch to wait for.
        let isSwitchingTab = homeTab.map { "findHomeTab(\($0))?.getAttribute('aria-selected') === 'false'" } ?? "false"
        return reportReady(
            when: """
                \(findHomeTab)
                const main = document.querySelector('main');
                if (!main || \(isSwitchingTab)) return null;
                if (main.querySelector('article')) return 800;
                if (!main.textContent.trim()) return null;
                return main.querySelector('[role="progressbar"]') ? 6000 : 3000;
                """)
    }

    // Reports that X is asking to log in, so that the cover doesn't hide the form.
    private static let reportLoginForm: String = reportReady(
        when: """
            return /login|flow|onboarding/.test(location.pathname) && document.querySelector('input') ? 1000 : null;
            """)

    // `check` is the body of a function returning how many milliseconds its condition has to keep
    // holding, or null while it doesn't hold.
    private static func reportReady(when check: String) -> String {
        """
        (() => {
          const report = () => webkit.messageHandlers.\(readyHandlerName).postMessage(true);
          if (!/(^|\\.)(x|twitter)\\.com$/.test(location.hostname)) {
            addEventListener('load', report, { once: true });
            return;
          }
          const requiredTime = () => {
        \(check)
          };
          let since = null;
          const timer = setInterval(() => {
            const required = requiredTime();
            if (required === null) {
              since = null;
              return;
            }
            since ??= Date.now();
            if (Date.now() - since >= required) {
              clearInterval(timer);
              report();
            }
          }, 200);
        })();
        """
    }

    // Tells ColumnWebView whether anything under the pointer can scroll further left or right. It's
    // checked when the pointer moves or something scrolls, and reported only when the answer changes.
    private static let reportHorizontalScroll: String = """
        (() => {
          let path = [];
          let scheduled = false;
          let last = '';
          const report = () => {
            scheduled = false;
            let left = false;
            let right = false;
            for (const element of path) {
              if (!(element instanceof Element)) continue;
              const range = element.scrollWidth - element.clientWidth;
              if (range <= 1) continue;
              const style = getComputedStyle(element);
              const isRoot = element === document.documentElement;
              const scrolls = isRoot ? !['hidden', 'clip'].includes(style.overflowX) : ['auto', 'scroll'].includes(style.overflowX);
              if (!scrolls) continue;
              const start = style.direction === 'rtl' ? -range : 0;
              left = left || element.scrollLeft > start + 1;
              right = right || element.scrollLeft < start + range - 1;
            }
            const state = JSON.stringify({ left, right });
            if (state !== last) {
              last = state;
              webkit.messageHandlers.\(horizontalScrollHandlerName).postMessage({ left, right });
            }
          };
          const schedule = () => {
            if (!scheduled) {
              scheduled = true;
              requestAnimationFrame(report);
            }
          };
          document.addEventListener('mousemove', (event) => {
            path = event.composedPath();
            schedule();
          }, { capture: true, passive: true });
          document.addEventListener('scroll', schedule, { capture: true, passive: true });
          report();
        })();
        """

    // Shares the page's DOM but not its JavaScript, so neither can get in the other's way.
    static let refreshWorld = WKContentWorld.world(name: "XDeckRefresh")

    // Remembers when the page was last used, for ColumnRefresher.
    private static let trackInput = WKUserScript(
        source: """
            // A feed may scroll inside a panel even when the window is at the top.
            const scrolledElements = new Set();
            document.addEventListener('scroll', ({ target }) => {
              if (!(target instanceof Element)) return;
              for (const element of scrolledElements) {
                if (!element.isConnected || element.scrollTop <= 50) scrolledElements.delete(element);
              }
              if (target.scrollTop > 50) scrolledElements.add(target);
            }, { capture: true, passive: true });

            let position = '';
            for (const type of ['wheel', 'mousemove', 'mousedown', 'keydown', 'input']) {
              addEventListener(type, (event) => {
                if (type === 'mousemove') {
                  // Also sent when the page moves under a pointer that's at rest.
                  const newPosition = `${event.screenX},${event.screenY}`;
                  if (newPosition === position) return;
                  position = newPosition;
                }
                globalThis.lastInput = Date.now();
              }, { capture: true, passive: true });
            }
            """,
        injectionTime: .atDocumentStart, forMainFrameOnly: true, in: refreshWorld)

    // Each rule gets its own user scripts, so that an error in one doesn't stop the others.
    private static func userScripts(for rule: AppConfig.Rule) -> [WKUserScript] {
        var scripts: [WKUserScript] = []
        if !rule.css.isEmpty, let css = javaScriptString(rule.css) {
            // Added right away to avoid a flash of the unstyled page, then moved after the page's own
            // style sheets so that it wins over rules of the same specificity.
            let source = """
                (() => {
                  const style = document.createElement('style');
                  style.dataset.xdeckRule = '\(rule.id)';
                  style.textContent = \(css);
                  const append = () => document.documentElement.appendChild(style);
                  append();
                  document.addEventListener('DOMContentLoaded', append);
                })();
                """
            scripts.append(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if !rule.js.isEmpty {
            // Wrapped in a function so that rules declaring the same names don't collide.
            let source = "(() => {\n\(rule.js)\n})();"
            scripts.append(WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        return scripts
    }

    private static func javaScriptString(_ string: String) -> String? {
        (try? JSONEncoder().encode(string)).flatMap { String(data: $0, encoding: .utf8) }
    }

    private static let global: String = """
        window.onerror = function(msg, url, line, column, error) {
            const message = JSON.stringify({ type: "debug", body: `❌️ ${msg}` });
            webkit.messageHandlers.\(Self.handlerName).postMessage(message);
        };
        window.console.error = function(msg) {
            const message = JSON.stringify({ type: "debug", body: `❌️ ${msg}` });
            webkit.messageHandlers.\(Self.handlerName).postMessage(message);
        };
        window.console.warn = function(msg) {
            const message = JSON.stringify({ type: "debug", body: `⚠️ ${msg}` });
            webkit.messageHandlers.\(Self.handlerName).postMessage(message);
        };
        window.console.info = function(msg) {
            const message = JSON.stringify({ type: "debug", body: `ℹ️ ${msg}` });
            webkit.messageHandlers.\(Self.handlerName).postMessage(message);
        };
        window.console.log = function(msg) {
            const message = JSON.stringify({ type: "debug", body: `ℹ️ ${msg}` });
            webkit.messageHandlers.\(Self.handlerName).postMessage(message);
        };

        \(getElementsByXPath)

        // Like TweetDeck: clicking the date of the open post (a link to the page you're on) opens it in the browser
        document.addEventListener('click', (event) => {
            const link = event.isTrusted && event.target.closest?.('a[href]');
            if (!link || link.href !== location.href || !/^\\/\\w+\\/status\\/\\d+$/.test(location.pathname)) return;
            event.preventDefault();
            event.stopImmediatePropagation();
            webkit.messageHandlers.\(Self.handlerName).postMessage(JSON.stringify({ type: "openPost", body: link.href }));
        }, true);

        \(waitForElement)
    """

    private static let hidePostArea: String = """
        const style = document.createElement('style');
        style.type = 'text/css';
        style.innerHTML = "div:has(> main):has(> :nth-child(4)) > main div:has(> div > div[role='progressbar']) { display: none; }";
        document.querySelector('head').appendChild(style);
    """

    private static let findUserName: String = """
        // X serves some accounts a UI without data-testid attributes, and aria-label is localized
        // (e.g. "Profilo" in Italian), so find the profile link by its href only: in the nav that
        // links to /home and /notifications, it's the link to a single path segment that isn't a
        // known section.
        const reservedPaths = new Set([
            'home', 'explore', 'notifications', 'messages', 'search', 'settings', 'compose',
            'jobs', 'communities', 'bookmarks', 'lists', 'login', 'logout', 'signup', 'i',
        ]);
        const findUserName = () => {
            const nav = [...document.querySelectorAll('nav')].find((nav) =>
                nav.querySelector("a[href='/home']") && nav.querySelector("a[href='/notifications']"));
            if (!nav) return null;
            for (const link of nav.querySelectorAll('a[href]')) {
                const match = link.getAttribute('href').match(/^\\/([A-Za-z0-9_]{1,15})$/);
                if (match && !reservedPaths.has(match[1].toLowerCase())) return match[1];
            }
            return null;
        };
        const reportUserName = () => {
            const userName = findUserName();
            if (!userName) return false;
            const message = JSON.stringify({ type: "userName", body: userName });
            webkit.messageHandlers.\(Self.handlerName).postMessage(message);
            return true;
        };
        if (!reportUserName()) {
            const observer = new MutationObserver(() => {
                if (reportUserName()) observer.disconnect();
            });
            observer.observe(document.body, { childList: true, subtree: true });
        }
    """

    private static let findThemeColor: String = """
        waitForElement("meta[name='theme-color']", 0, (meta) => {
            // The theme-color meta tag can be rewritten multiple times while the SPA hydrates
            // (e.g. a default value first, then the value derived from the night_mode cookie),
            // so wait for it to stop changing before reporting it back.
            let debounceTimer = null;
            const reportWhenStable = () => {
                clearTimeout(debounceTimer);
                debounceTimer = setTimeout(() => {
                    const message = JSON.stringify({ type: "themeColor", body: meta.getAttribute('content') });
                    webkit.messageHandlers.\(Self.handlerName).postMessage(message);
                }, 500);
            };
            new MutationObserver(reportWhenStable).observe(meta, { attributes: true, attributeFilter: ['content'] });
            reportWhenStable();
        });
    """

    // Some X UIs show a bottom tab bar (home, search, notifications, chat, ...) in narrow columns.
    // In the columns after the first one it only repeats the first column's side menu, so hide it
    // there. Based on the fix suggested in https://github.com/morishin/XDeck/issues/48, but
    // without polling: the bar is the nav outside <header> (the side menu, already hidden in these
    // columns) that links to both /home and /notifications. It's marked on DOM changes (debounced)
    // and hidden by a stylesheet, together with its sticky container if it has one.
    private static let hideBottomBar: String = """
        const markBottomBar = () => {
          document.querySelectorAll('nav:has(a[href="/home"]):has(a[href="/notifications"])').forEach((nav) => {
            if (nav.closest('header')) return;
            const parent = nav.parentElement;
            const bar = parent && getComputedStyle(parent).position === 'sticky' ? parent : nav;
            bar.setAttribute('data-xdeck-bottom-bar', '');
          });
        };

        const style = document.createElement('style');
        style.textContent = '[data-xdeck-bottom-bar] { display: none !important; }';
        document.head.appendChild(style);
        let markBottomBarTimer;
        new MutationObserver(() => {
          clearTimeout(markBottomBarTimer);
          markBottomBarTimer = setTimeout(markBottomBar, 100);
        }).observe(document.body, { childList: true, subtree: true });
        markBottomBar();
        """

    // Only the side menu: some X UIs also use <header> for a page's own top bar inside <main>,
    // such as the one with the search box on the search page.
    private static let hideSideHeader: String = """
        const style = document.createElement('style');
        style.type = 'text/css';
        style.innerHTML = "header:not(main header) { display: none !important; }";
        document.querySelector('head').appendChild(style);
        """

    private static let clickForYouTab: String = clickHomeTab(0)

    private static let clickFollowingTab: String = clickHomeTab(1)

    private static func clickHomeTab(_ index: Int) -> String {
        """
        \(findHomeTab)
        const observer = new MutationObserver(() => {
            const tab = findHomeTab(\(index));
            if (!tab) return;
            observer.disconnect();
            // Clicking the selected tab again can open its menu.
            if (tab.getAttribute('aria-selected') !== 'true') tab.click();
        });
        observer.observe(document.body, { childList: true, subtree: true });
        """
    }

    // The tabs at the top of Home: "For you", "Following", then pinned lists. Some X UIs make them
    // links to /home, others plain elements. Their labels are localized, so they're found by position.
    private static let findHomeTab: String = """
        function findHomeTab(index) {
            const links = document.querySelectorAll("a[href='/home'][role='tab']");
            if (links.length) return links[index];
            if (location.pathname !== '/home') return undefined;
            return document.querySelectorAll("main [role='tablist'] [role='tab']")[index];
        }
        """

    private static func wrapOnLoad(contents: [String]) -> String {
        return """
            \(waitForElement)
            document.addEventListener('DOMContentLoaded', () => {
                \(contents.map {
                    """
                    (() => {
                        \($0)
                    })();
                    """
                }.joined(separator: "\n"))
            });
            """
    }

    private static let waitForElement: String = """
        function waitForElement(selector, index, callback, once=true) {
            const observer = new MutationObserver((mutationsList, observer) => {
                const element = document.querySelectorAll(selector)[index];
                if (element) {
                    callback(element);
                    if (once) {
                        observer.disconnect();
                    }
                }
            });
            observer.observe(document.body, { childList: true, subtree: true });
        }
        """

    private static let getElementsByXPath: String = """
        function getElementsByXPath(xpath, parent) {
          let results = [];
          let query = document.evaluate(
            xpath,
            parent || document,
            null,
            XPathResult.ORDERED_NODE_SNAPSHOT_TYPE,
            null
          );
          for (let i = 0, length = query.snapshotLength; i < length; i++) {
            results.push(query.snapshotItem(i));
          }
          return results;
        }
        """

    // X serves some accounts a UI without data-testid attributes, so ads are found by structure
    // only. A regular post (a top-level article; quoted posts may be nested articles) links to its
    // own permalink (/<user>/status/<id>) from its date, while an ad doesn't (it only links to e.g.
    // /<user>/status/<id>/analytics). The date isn't always a <time> element and its text is
    // localized, so only the link's href is used. Posts that haven't rendered any content yet are
    // left alone. If most posts on the page look like ads, the page structure must have changed,
    // so hide nothing rather than every post.
    //
    // An ad's timeline cell is the outermost ancestor that contains no other post, since the cells
    // are siblings. If no such ancestor has another post next to it (e.g. the ad is the only post
    // on the page), hide just the article rather than risk hiding unrelated content.
    //
    // Ads are collapsed with a marker attribute and a stylesheet rather than display: none, since
    // the timeline is a virtualized list that has to keep measuring its cells. The marker is
    // recomputed on every pass, so a post misjudged while it was still loading comes back.
    private static let findAdCells: String = """
        function findAdCells() {
          const permalink = /^\\/\\w+\\/status\\/\\d+$/;
          const hasPermalink = (post) => [...post.querySelectorAll('a[href]')].some((link) => {
            try {
              const url = new URL(link.href);
              return url.origin === location.origin && permalink.test(url.pathname);
            } catch (_) {
              return false;
            }
          });
          const posts = [...document.querySelectorAll('article')].filter((article) => !article.parentElement?.closest('article'));
          const ads = posts.filter((post) => post.textContent.trim() && !hasPermalink(post));
          const cells = new Set();
          if (ads.length * 2 > posts.length) return cells;
          const postCount = (element) => posts.filter((post) => element.contains(post)).length;
          ads.forEach((ad) => {
            let cell = ad;
            while (cell.parentElement && postCount(cell.parentElement) === 1) {
              cell = cell.parentElement;
            }
            cells.add(cell.parentElement ? cell : ad);
          });
          return cells;
        }
        """

    // X picks its theme from the night_mode cookie: 0 is light, anything else is one of its dark
    // themes, which is left as the user picked it on X.
    static func themeScript(isDark: Bool) -> String {
        """
        (() => {
          const mode = document.cookie.match(/(?:^|;\\s*)night_mode=(\\d+)/)?.[1];
          if (mode === undefined || (mode !== '0') !== \(isDark)) {
            document.cookie = 'night_mode=\(isDark ? 1 : 0); domain=.x.com; path=/; max-age=31536000';
          }
        })();
        """
    }

    // Added and replaced by WebView as the theme changes.
    static func themeUserScript(isDark: Bool) -> WKUserScript {
        WKUserScript(source: themeScript(isDark: isDark), injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    // Injected into every page load while Hide Ads is on. It's a separate user script from the ones
    // built by makeConfiguration so that WebView can add or remove it when the toggle changes;
    // otherwise a reload would keep running whatever was injected when the web view was created.
    static var hideAdsUserScript: WKUserScript {
        WKUserScript(source: wrapOnLoad(contents: [hideAds]), injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    static let hideAds: String = """
        \(findAdCells)

        function hideAds() {
          if (!document.getElementById('xdeck-hide-ads')) {
            const style = document.createElement('style');
            style.id = 'xdeck-hide-ads';
            style.textContent = '[data-xdeck-ad] { height: 1px !important; min-height: 0 !important; overflow: hidden !important; padding: 0 !important; border: 0 !important; visibility: hidden !important; }';
            document.head.appendChild(style);
          }
          const cells = findAdCells();
          document.querySelectorAll('[data-xdeck-ad]').forEach((element) => {
            if (!cells.has(element)) element.removeAttribute('data-xdeck-ad');
          });
          cells.forEach((cell) => cell.setAttribute('data-xdeck-ad', ''));
        }

        if (!window.hideAdsMutationObserver) {
          let hideAdsTimer;
          let observer = new MutationObserver(() => {
            clearTimeout(hideAdsTimer);
            hideAdsTimer = setTimeout(hideAds, 100);
          });

          observer.observe(document.body, {
            childList: true,
            subtree: true,
          });

          window.hideAdsMutationObserver = observer;
        }

        hideAds();
        """

    static let showAds: String = """
        (() => {
          if (window.hideAdsMutationObserver) {
            window.hideAdsMutationObserver.disconnect();
            window.hideAdsMutationObserver = null;
          }

          document.querySelectorAll('[data-xdeck-ad]').forEach((element) => element.removeAttribute('data-xdeck-ad'));
        })();
    """

    private static func detectMediaOverlay(columnID: Int) -> String {
        return """
            (function() {
                var mediaExpanded = false;
                const originalPushState = history.pushState;
                history.pushState = function() {
                    originalPushState.apply(this, arguments);
                    const url = window.location.href;
                    if (!mediaExpanded && /\\/(photo|video)\\/\\d+/.test(url)) {
                        mediaExpanded = true;
                        const message = JSON.stringify({ type: "mediaOverlay", body: String(\(columnID)) });
                        webkit.messageHandlers.\(Self.handlerName).postMessage(message);
                    }
                };
                window.addEventListener('popstate', function() {
                    const url = window.location.href;
                    if (mediaExpanded && !/\\/(photo|video)\\/\\d+/.test(url)) {
                        mediaExpanded = false;
                        const message = JSON.stringify({ type: "mediaOverlay", body: "close" });
                        webkit.messageHandlers.\(Self.handlerName).postMessage(message);
                    }
                });
            })();
        """
    }
}

