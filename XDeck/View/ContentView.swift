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

    func makeCoordinator() -> Coordinator { Coordinator() }

    class Coordinator {
        var lastHandledFitRequestToken = 0
    }
}

struct ContentView: View {
    var appConfig: AppConfig

    @AppStorage("pageZoom") var pageZoom: Double = 1
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var externalLinks = ExternalLinks.shared

    @State var isLoading: Bool = false
    @State var isShowingAlert: Bool = false
    @State var alertMessage: String? = nil
    // The theme color the page reported. Until it has, a default for the current theme is used.
    @State var pageColor: Color? = nil

    @State var refreshSwitch: Bool = false

    @State var webViewMessage: String? = nil
    @State var loginViewMessage: String? = nil
    @State var expandedColumnIndex: Int? = nil

    @State var measuredContentWidth: CGFloat = 0
    @State var hasFitWindowToContent = false
    @State var fitWindowRequestToken = 0

    @State var homeUrl: URL = URL(string: "https://x.com/home")!
    @State var notificationsUrl: URL = URL(string: "https://x.com/notifications")!
    @State var profileUrl: URL? = nil

    private static let sideHeaderWidth: CGFloat = AppConfig.sideHeaderWidth
    private var backgroundColor: Color {
        pageColor ?? Self.defaultBackgroundColor(for: colorScheme)
    }
    private static func defaultBackgroundColor(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(hex: "#17202A") : Color(hex: "#FFFFFF")
    }
    private static func borderColor(for backgroundColor: Color) -> Color {
        backgroundColor == Color.white ? Color(hex: "#EFF3F4") : Color(hex: "#38444D")
    }
    private static func textColor(for backgroundColor: Color) -> Color {
        backgroundColor == Color.white ? Color(hex: "#536471") : Color(hex: "#8b98a5")
    }

    init(appConfig: AppConfig) {
        self.appConfig = appConfig
    }

    // When columnWidth isn't set, column width is derived from the window's own width
    // (see `baseWidth` below), so fitting the window to the column width would be circular.
    // The fit-to-content feature only makes sense when columnWidth is explicitly configured.
    private var isWindowFittingEnabled: Bool { appConfig.columnWidth != nil }

    @ViewBuilder
    private func makeColumn(
        column: AppConfig.Column, columnIndex: Int, isLeftMostXColumn: Bool, profileUrl: Binding<URL?>, columnWidth: CGFloat
    )
        -> some View
    {
        let width = isLeftMostXColumn ? columnWidth + Self.sideHeaderWidth : columnWidth

        let externalLink = isLeftMostXColumn ? externalLinks.pending : nil
        let rules = appConfig.rules(for: column)
        let baseConfiguration: [WebViewConfigurations.OnLoadScript] = {
            var scripts: [WebViewConfigurations.OnLoadScript] = [.global, .detectMediaOverlay(columnIndex: columnIndex)]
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
                refreshSwitch: refreshSwitch,
                externalLink: externalLink,
                configuration: WebViewConfigurations.makeConfiguration(
                    onLoadScripts: baseConfiguration + [.clickForYouTab], rules: rules, hideAds: appConfig.isHidingAds)
            ).frame(width: width)
        case .following:
            WebView(
                isLoading: $isLoading, url: $homeUrl, alertMessage: $alertMessage,
                messageFromWebView: $webViewMessage,
                refreshSwitch: refreshSwitch,
                externalLink: externalLink,
                configuration: WebViewConfigurations.makeConfiguration(
                    onLoadScripts: baseConfiguration + [.clickFollowingTab], rules: rules, hideAds: appConfig.isHidingAds)
            ).frame(width: width)
        case .notifications:
            WebView(
                isLoading: $isLoading, url: $notificationsUrl,
                alertMessage: $alertMessage,
                messageFromWebView: $webViewMessage,
                refreshSwitch: refreshSwitch,
                externalLink: externalLink,
                configuration: WebViewConfigurations.makeConfiguration(
                    onLoadScripts: baseConfiguration, rules: rules, hideAds: appConfig.isHidingAds)
            ).frame(width: width)
        case .profile:
            if let url = Binding(profileUrl) {
                WebView(
                    isLoading: $isLoading, url: url, alertMessage: $alertMessage,
                    messageFromWebView: $webViewMessage,
                    refreshSwitch: refreshSwitch,
                    externalLink: externalLink,
                    configuration: WebViewConfigurations.makeConfiguration(
                        onLoadScripts: baseConfiguration, rules: rules, hideAds: appConfig.isHidingAds)
                ).frame(width: width)
            }
        case .custom:
            if let urlString = column.url, let url = URL(string: urlString) {
                WebView(
                    isLoading: $isLoading, url: .constant(url), alertMessage: $alertMessage,
                    messageFromWebView: $webViewMessage,
                    refreshSwitch: refreshSwitch,
                    externalLink: externalLink,
                    configuration: WebViewConfigurations.makeConfiguration(
                        onLoadScripts: baseConfiguration, rules: rules, hideAds: appConfig.isHidingAds)
                ).frame(width: width)
            }
        }
        EmptyView()
    }

    lazy var leftMostXColumnIndex: Int? = {
        return appConfig.columns.firstIndex { $0.isXColumn }
    }()

    var body: some View {
        GeometryReader { geometry in
                    // Determine the number of columns from the appConfig.
                    let columnCount = appConfig.columns.count

                    // If a manual width is provided in the app config, use it;
                    // otherwise compute the base width dynamically.
                    let manualWidth = appConfig.columnWidth.map(CGFloat.init)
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
                        // Update zoom buttons to change only the zoom factor.
                        Button("+") {
                            pageZoom += 0.2
                        }
                        .keyboardShortcut("+")
                        .opacity(0)

                        Button("-") {
                            pageZoom -= 0.2
                        }
                        .keyboardShortcut("-")
                        .opacity(0)

                        Button(".") {
                            pageZoom = 1
                        }
                        .keyboardShortcut(".")
                        .opacity(0)

                        Button("r") {
                            refreshSwitch.toggle()
                        }
                        .keyboardShortcut("r")
                        .opacity(0)

                        if isWindowFittingEnabled {
                            Button("f") {
                                fitWindowRequestToken += 1
                            }
                            .keyboardShortcut("f")
                            .opacity(0)
                        }

                        if profileUrl != nil {
                            VStack(alignment: .leading, spacing: 0) {
                                // Its own ScrollView, separate from the bottom toolbar below: the toolbar's
                                // natural width can be wider than a narrow column configuration, and scrolling
                                // to see the rest of it shouldn't also scroll the columns out of view.
                                ScrollView(.horizontal) {
                                    VStack(alignment: .leading, spacing: 0) {
                                        HStack(spacing: 0) {
                                            ForEach(appConfig.columns.indices, id: \.self) { index in
                                                let isLeftMostXColumn =
                                                    index == (appConfig.columns.firstIndex { $0.isXColumn } ?? -1)
                                                let isExpanded = expandedColumnIndex == index
                                                let isHidden = expandedColumnIndex != nil && !isExpanded
                                                let effectiveWidth: CGFloat = isExpanded
                                                    ? (isLeftMostXColumn ? geometry.size.width - Self.sideHeaderWidth : geometry.size.width)
                                                    : dynamicColumnWidth
                                                makeColumn(
                                                    column: appConfig.columns[index],
                                                    columnIndex: index,
                                                    isLeftMostXColumn: isLeftMostXColumn,
                                                    profileUrl: $profileUrl,
                                                    columnWidth: isHidden ? 0 : effectiveWidth
                                                )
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
                                .alert(isPresented: $isShowingAlert) {
                                    Alert(title: Text(alertMessage ?? ""))
                                }

                                if appConfig.showBottomBar ?? true {
                                    ScrollView(.horizontal) {
                                        HStack(spacing: 24) {
                                            UpdateButton()
                                            Text("⌘+ Zoom In")
                                                .foregroundColor(Self.textColor(for: backgroundColor))
                                            Text("⌘- Zoom out")
                                                .foregroundColor(Self.textColor(for: backgroundColor))
                                            Text("⌘. Reset Zoom")
                                                .foregroundColor(Self.textColor(for: backgroundColor))
                                            Text("⌘R Refresh")
                                                .foregroundColor(Self.textColor(for: backgroundColor))
                                            if isWindowFittingEnabled {
                                                Text("⌘F Fit Window")
                                                    .foregroundColor(Self.textColor(for: backgroundColor))
                                            }
                                            OpenSettingsButton {
                                                Text("⌘, Settings")
                                                    .foregroundColor(Self.textColor(for: backgroundColor))
                                            }
                                            .buttonStyle(.plain)
                                            Spacer()
                                        }
                                        // Without this, the trailing Spacer expands to fill whatever width the
                                        // enclosing ScrollView proposes, making this row's measured width track the
                                        // window's current width instead of its own natural content width.
                                        .fixedSize(horizontal: true, vertical: false)
                                        .foregroundColor(Self.textColor(for: backgroundColor))
                                        .padding()
                                        .frame(minWidth: geometry.size.width, alignment: .leading)
                                        .overlay(
                                            Rectangle()
                                                .frame(height: 1, alignment: .top)
                                                .foregroundColor(Self.borderColor(for: backgroundColor)),
                                            alignment: .top
                                        )
                                    }
                                }
                            }
                        } else {
                            LoginView(
                                isShowingAlert: $isShowingAlert,
                                alertMessage: $alertMessage,
                                loginViewMessage: $loginViewMessage
                            )
                        }

                    }
                    .background(backgroundColor)
                    .background {
                        if isWindowFittingEnabled {
                            WindowWidthFitter(
                                contentWidth: measuredContentWidth, hasFit: $hasFitWindowToContent,
                                fitRequestToken: fitWindowRequestToken)
                        }
                    }
                    .onPreferenceChange(ContentWidthPreferenceKey.self) { measuredContentWidth = $0 }
                    .onChange(of: colorScheme) { _ in pageColor = nil }
                    // An expanded column would hide the one that shows the link.
                    .onChange(of: externalLinks.pending) { link in
                        if link != nil { expandedColumnIndex = nil }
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
                                    expandedColumnIndex = nil
                                } else if let index = Int(message.body) {
                                    expandedColumnIndex = index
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
