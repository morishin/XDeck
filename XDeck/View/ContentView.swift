import SwiftUI
import WebKit

private struct ContentWidthPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Resizes the window's width to match the actual rendered content width: once automatically,
/// the first time it's known, and again whenever `fitRequestToken` changes (the user pressing
/// ⌘F). The exact fit can't be computed in advance from config alone (WebView/scrollbar
/// rendering introduces small, hard-to-predict width differences), so this measures the real
/// layout instead.
private struct WindowWidthFitter: NSViewRepresentable {
    let contentWidth: CGFloat
    @Binding var hasFit: Bool
    let fitRequestToken: Int

    func makeNSView(context: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard contentWidth > 0, let window = nsView.window else { return }
        let isManualRequest = fitRequestToken != context.coordinator.lastHandledFitRequestToken
        guard !hasFit || isManualRequest else { return }
        context.coordinator.lastHandledFitRequestToken = fitRequestToken

        let maxWidth = (window.screen ?? NSScreen.main)?.visibleFrame.width ?? contentWidth
        let targetWidth = min(contentWidth, maxWidth)
        DispatchQueue.main.async {
            var frame = window.frame
            frame.size.width = targetWidth
            window.setFrame(frame, display: true)
            hasFit = true
        }
    }

    // Requests made before this view existed have been handled.
    func makeCoordinator() -> Coordinator { Coordinator(lastHandledFitRequestToken: fitRequestToken) }

    class Coordinator {
        var lastHandledFitRequestToken: Int

        init(lastHandledFitRequestToken: Int) {
            self.lastHandledFitRequestToken = lastHandledFitRequestToken
        }
    }
}

struct ContentView: View {
    var appConfig: AppConfig
    var setRefreshInterval: (_ interval: Int, _ columnID: Int) throws -> Void

    @AppStorage("pageZoom") var pageZoom: Double = 1
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var externalLinks = ExternalLinks.shared
    @ObservedObject private var viewActions = ViewActions.shared
    @ObservedObject private var liveSettings = LiveSettings.shared

    @State var isLoading: Bool = false
    @State var isShowingAlert: Bool = false
    @State var alertMessage: String? = nil
    // The theme color the page reported. Until it has, a default for the current theme is used.
    @State var pageColor: Color? = nil

    @State var webViewMessage: String? = nil
    @State var loginViewMessage: String? = nil
    @State var expandedColumnID: Int? = nil

    // The cover shown while XDeck starts.
    @State private var readyColumns: Set<Int> = []
    @State private var isLoginFormShown = false
    @State private var isCovered = true

    @State var measuredContentWidth: CGFloat = 0
    @State var hasFitWindowToContent: Bool

    @State var homeUrl: URL = URL(string: "https://x.com/home")!
    @State var notificationsUrl: URL = URL(string: "https://x.com/notifications")!
    @State var profileUrl: URL? = nil

    private static let sideHeaderWidth: CGFloat = AppConfig.sideHeaderWidth
    private static let windowButtonsWidth: CGFloat = 76
    private var backgroundColor: Color {
        pageColor ?? Self.defaultBackgroundColor(for: colorScheme)
    }
    private static func defaultBackgroundColor(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(hex: "#17202A") : Color(hex: "#FFFFFF")
    }
    private static func textColor(for backgroundColor: Color) -> Color {
        backgroundColor == Color.white ? Color(hex: "#536471") : Color(hex: "#8b98a5")
    }

    init(appConfig: AppConfig, setRefreshInterval: @escaping (_ interval: Int, _ columnID: Int) throws -> Void) {
        self.appConfig = appConfig
        self.setRefreshInterval = setRefreshInterval
        // The window is fitted by itself only if XDeck starts with a fixed width, not when one is set
        // while it's running.
        _hasFitWindowToContent = State(initialValue: appConfig.columnWidth == nil)
    }

    // When columnWidth isn't set, column width is derived from the window's own width
    // (see `baseWidth` below), so fitting the window to the column width would be circular.
    // The fit-to-content feature only makes sense when columnWidth is explicitly configured.
    private var isWindowFittingEnabled: Bool { liveSettings.columnWidth != nil }

    // The columns that have a web view to wait for.
    private var loadingColumns: Set<Int> {
        Set(appConfig.columns.indices.filter {
            appConfig.columns[$0].type != .custom || appConfig.columns[$0].url.flatMap(URL.init(string:)) != nil
        })
    }

    private var isStartupComplete: Bool {
        profileUrl == nil ? isLoginFormShown : loadingColumns.isSubset(of: readyColumns)
    }

    // The login check counts as one step, and so does each column.
    private var startupProgress: Double {
        Double((profileUrl == nil ? 0 : 1) + readyColumns.count) / Double(loadingColumns.count + 1)
    }

    private var startupStatus: String {
        profileUrl == nil ? "Checking login…" : "Loading columns (\(readyColumns.count)/\(loadingColumns.count))"
    }

    private var waitingColumnNames: String {
        loadingColumns.subtracting(readyColumns).sorted().map { id in
            let column = appConfig.columns[id]
            // There can be several custom columns.
            guard column.type == .custom, let url = column.url.flatMap(URL.init(string:)), let host = url.host() else {
                return column.type.title
            }
            return host + url.path()
        }
        .joined(separator: ", ")
    }

    @ViewBuilder
    private func makeColumn(
        column: AppConfig.Column, columnID: Int, isLeftMostXColumn: Bool, profileUrl: Binding<URL?>, columnWidth: CGFloat
    )
        -> some View
    {
        let width = isLeftMostXColumn ? columnWidth + Self.sideHeaderWidth : columnWidth

        let externalLink = isLeftMostXColumn ? externalLinks.pending : nil
        let rules = appConfig.rules(for: column)
        let baseConfiguration: [WebViewConfigurations.OnLoadScript] = {
            let homeTab: Int? = column.type == .forYou ? 0 : column.type == .following ? 1 : nil
            var scripts: [WebViewConfigurations.OnLoadScript] = [
                .global, .detectMediaOverlay(columnID: columnID), .reportColumnReady(homeTab: homeTab),
            ]
            if isLeftMostXColumn {
                scripts.append(.findThemeColor)
            } else if column.isXColumn {
                scripts.append(contentsOf: [.hideSideHeader, .hideBottomBar, .hidePostArea])
            }
            return scripts
        }()

        switch column.type {
        case .forYou:
            WebView(
                isLoading: $isLoading, url: $homeUrl, alertMessage: $alertMessage,
                messageFromWebView: $webViewMessage,
                columnID: columnID,
                refreshSwitch: viewActions.refreshSwitch,
                externalLink: externalLink,
                hideAds: liveSettings.hideAds,
                configuration: WebViewConfigurations.makeConfiguration(
                    onLoadScripts: baseConfiguration + [.clickForYouTab], rules: rules),
                onReady: { readyColumns.insert(columnID) }
            ).frame(width: width)
        case .following:
            WebView(
                isLoading: $isLoading, url: $homeUrl, alertMessage: $alertMessage,
                messageFromWebView: $webViewMessage,
                columnID: columnID,
                refreshSwitch: viewActions.refreshSwitch,
                externalLink: externalLink,
                hideAds: liveSettings.hideAds,
                configuration: WebViewConfigurations.makeConfiguration(
                    onLoadScripts: baseConfiguration + [.clickFollowingTab], rules: rules),
                onReady: { readyColumns.insert(columnID) }
            ).frame(width: width)
        case .notifications:
            WebView(
                isLoading: $isLoading, url: $notificationsUrl,
                alertMessage: $alertMessage,
                messageFromWebView: $webViewMessage,
                columnID: columnID,
                refreshSwitch: viewActions.refreshSwitch,
                externalLink: externalLink,
                hideAds: liveSettings.hideAds,
                configuration: WebViewConfigurations.makeConfiguration(
                    onLoadScripts: baseConfiguration, rules: rules),
                onReady: { readyColumns.insert(columnID) }
            ).frame(width: width)
        case .profile:
            if let url = Binding(profileUrl) {
                WebView(
                    isLoading: $isLoading, url: url, alertMessage: $alertMessage,
                    messageFromWebView: $webViewMessage,
                    columnID: columnID,
                    refreshSwitch: viewActions.refreshSwitch,
                    externalLink: externalLink,
                    hideAds: liveSettings.hideAds,
                    configuration: WebViewConfigurations.makeConfiguration(
                        onLoadScripts: baseConfiguration, rules: rules),
                    onReady: { readyColumns.insert(columnID) }
                ).frame(width: width)
            }
        case .custom:
            if let urlString = column.url, let url = URL(string: urlString) {
                WebView(
                    isLoading: $isLoading, url: .constant(url), alertMessage: $alertMessage,
                    messageFromWebView: $webViewMessage,
                    columnID: columnID,
                    refreshSwitch: viewActions.refreshSwitch,
                    externalLink: externalLink,
                    hideAds: liveSettings.hideAds,
                    configuration: WebViewConfigurations.makeConfiguration(
                        onLoadScripts: baseConfiguration, rules: rules),
                    onReady: { readyColumns.insert(columnID) }
                ).frame(width: width)
            }
        }
        EmptyView()
    }

    lazy var leftMostXColumnIndex: Int? = {
        return appConfig.columns.firstIndex { $0.isXColumn }
    }()

    private func makeRefreshControl(columnID: Int, isLeftMostXColumn: Bool) -> some View {
        RefreshControl(
            columnID: columnID,
            columnTitle: appConfig.columns[columnID].type.title,
            interval: liveSettings.refreshIntervals[columnID],
            setInterval: { interval in
                do {
                    try setRefreshInterval(interval, columnID)
                } catch {
                    alertMessage = error.localizedDescription
                    isShowingAlert = true
                }
            },
            column: ColumnRefresher.shared.column(columnID)
        )
        .foregroundColor(Self.textColor(for: backgroundColor))
        // Lined up with the posts, which are next to X's side menu in the leftmost X column, and clear
        // of the window's buttons.
        .padding(.leading, isLeftMostXColumn || columnID == liveSettings.columnOrder.first ? Self.sideHeaderWidth + 16 : 16)
    }

    // The version and the settings button, at the right end of the title bar.
    private func titleBarItems(height: CGFloat) -> some View {
        // The refresh controls pass behind both ends as the columns scroll.
        let cover = isCovered ? Color.clear : backgroundColor
        return HStack(spacing: 0) {
            cover
                .frame(width: Self.windowButtonsWidth)
                .allowsHitTesting(false)
            Spacer()
            HStack(spacing: 10) {
                UpdateButton()
                OpenSettingsButton {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.plain)
                .help("Settings (⌘,)")
            }
            .font(.callout)
            .controlSize(.small)
            .foregroundColor(Self.textColor(for: backgroundColor))
            .padding(.horizontal, 10)
            .frame(height: height)
            .background(cover)
        }
        .frame(height: height)
        .frame(maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }

    var body: some View {
        GeometryReader { geometry in
                    // Determine the number of columns from the appConfig.
                    let columnCount = appConfig.columns.count

                    // If a manual width is provided in the app config, use it;
                    // otherwise compute the base width dynamically.
                    let manualWidth = liveSettings.columnWidth.map(CGFloat.init)
                    let baseWidth: CGFloat = {
                        if let manualWidth = manualWidth {
                            return manualWidth
                        } else {
                            // For one column, reserve space for the side header.
                            if columnCount == 1 {
                                return geometry.size.width - Self.sideHeaderWidth
                            } else {
                                // With multiple columns, subtract the side header width from the total available width.
                                return (geometry.size.width - Self.sideHeaderWidth) / CGFloat(columnCount)
                            }
                        }
                    }()

                    // Apply the zoom factor.
                    let dynamicColumnWidth = baseWidth * CGFloat(pageZoom)

                    ZStack {
                        if profileUrl != nil {
                            ScrollView(.horizontal) {
                                VStack(alignment: .leading, spacing: 0) {
                                    HStack(spacing: 0) {
                                        // A column's id is its index in the config XDeck started with, so
                                        // that its web view moves with it when the columns are reordered.
                                        ForEach(liveSettings.columnOrder, id: \.self) { id in
                                            let isLeftMostXColumn =
                                                id == liveSettings.columnOrder.first { appConfig.columns[$0].isXColumn }
                                            let isExpanded = expandedColumnID == id
                                            let isHidden = expandedColumnID != nil && !isExpanded
                                            let effectiveWidth: CGFloat = isExpanded
                                                ? (isLeftMostXColumn ? geometry.size.width - Self.sideHeaderWidth : geometry.size.width)
                                                : dynamicColumnWidth
                                            VStack(alignment: .leading, spacing: 0) {
                                                makeRefreshControl(columnID: id, isLeftMostXColumn: isLeftMostXColumn)
                                                    .frame(height: geometry.safeAreaInsets.top)
                                                makeColumn(
                                                    column: appConfig.columns[id],
                                                    columnID: id,
                                                    isLeftMostXColumn: isLeftMostXColumn,
                                                    profileUrl: $profileUrl,
                                                    columnWidth: isHidden ? 0 : effectiveWidth
                                                )
                                                // The leftmost X column runs other scripts, which take a new web view.
                                                .id(isLeftMostXColumn)
                                            }
                                            .frame(width: isHidden ? 0 : nil, alignment: .leading)
                                            .opacity(isHidden ? 0 : 1)
                                        }
                                    }
                                }
                                // Measured here so the window fits the columns themselves.
                                .background {
                                    if isWindowFittingEnabled {
                                        GeometryReader { contentGeometry in
                                            Color.clear.preference(
                                                key: ContentWidthPreferenceKey.self, value: contentGeometry.size.width)
                                        }
                                    }
                                }
                                .frame(minWidth: geometry.size.width, alignment: .leading)
                            }
                            // The columns' refresh controls are in the title bar.
                            .ignoresSafeArea(edges: .top)
                            .alert(isPresented: $isShowingAlert) {
                                Alert(title: Text(alertMessage ?? ""))
                            }
                        } else {
                            LoginView(
                                isShowingAlert: $isShowingAlert,
                                alertMessage: $alertMessage,
                                loginViewMessage: $loginViewMessage,
                                onLoginForm: { isLoginFormShown = true }
                            )
                        }

                        if isCovered {
                            LoadingCover(
                                progress: startupProgress, status: startupStatus,
                                detail: profileUrl == nil ? "" : waitingColumnNames,
                                background: Self.defaultBackgroundColor(for: colorScheme),
                                skip: { isCovered = false }
                            )
                            .transition(.opacity)
                            .zIndex(1)
                        }

                    }
                    .animation(.easeInOut(duration: 0.5), value: isCovered)
                    .onChange(of: isStartupComplete) { isComplete in
                        if isComplete { isCovered = false }
                    }
                    .background(backgroundColor)
                    .overlay {
                        titleBarItems(height: geometry.safeAreaInsets.top)
                    }
                    .background {
                        if isWindowFittingEnabled {
                            WindowWidthFitter(
                                contentWidth: measuredContentWidth, hasFit: $hasFitWindowToContent,
                                fitRequestToken: viewActions.fitWindowRequestToken)
                        }
                    }
                    .onPreferenceChange(ContentWidthPreferenceKey.self) { measuredContentWidth = $0 }
                    .onChange(of: colorScheme) { _ in pageColor = nil }
                    // An expanded column would hide the one that shows the link.
                    .onChange(of: externalLinks.pending) { link in
                        if link != nil { expandedColumnID = nil }
                    }
                    // The onChange modifiers for loginViewMessage, webViewMessage, and alertMessage remain unchanged.
                    .onChange(of: loginViewMessage) { loginViewMessage in
                        if let messageText = loginViewMessage,
                           let messageData = messageText.data(using: .utf8),
                           let message = try? JSONDecoder().decode(WebViewMessage.self, from: messageData) {
                            switch message.type {
                            case .userName:
                                if let url = URL(string: "https://x.com/\(message.body)") {
                                    profileUrl = url
                                }
                            case .themeColor:
                                let color = Color(hex: message.body)
                                pageColor = color
                            case .openPost:
                                break
                            case .mediaOverlay:
                                break
                            }
                        }
                    }
                    .onChange(of: webViewMessage) { rawMessage in
                        if let messageText = rawMessage,
                           let messageData = messageText.data(using: .utf8),
                           let message = try? JSONDecoder().decode(WebViewMessage.self, from: messageData) {
                            switch message.type {
                            case .userName:
                                if let url = URL(string: "https://x.com/\(message.body)") {
                                    profileUrl = url
                                }
                            case .themeColor:
                                let color = Color(hex: message.body)
                                pageColor = color
                            case .openPost:
                                break
                            case .mediaOverlay:
                                if message.body == "close" {
                                    expandedColumnID = nil
                                } else if let index = Int(message.body) {
                                    expandedColumnID = index
                                }
                            }
                        }
                    }
                    .onChange(of: alertMessage) { message in
                        isShowingAlert = message != nil
                    }
                } // End of GeometryReader
    }
}

//struct ContentView_Previews: PreviewProvider {
//    private static var defaultConfig: AppConfig {
//        return AppConfig(columns: [
//            AppConfig.Column(type: .forYou),
//            AppConfig.Column(type: .following),
//            AppConfig.Column(type: .notifications),
//            AppConfig.Column(type: .profile),
//        ])
//    }
//
//    static var previews: some View {
//        ContentView(appConfig: defaultConfig)
//            .frame(minWidth: 1280, minHeight: 900)
//    }
//}
