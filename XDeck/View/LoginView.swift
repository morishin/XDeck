import SwiftUI

struct LoginView: View {
    @State var isLoading: Bool = false
    @State var url: URL = URL(string: "https://x.com/login")!
    @Binding var isShowingAlert: Bool
    @Binding var alertMessage: String?
    @Binding var loginViewMessage: String?
    var onLoginForm: () -> Void = {}

    var body: some View {
        VStack {
            WebView(
                isLoading: $isLoading, url: $url, alertMessage: $alertMessage,
                messageFromWebView: $loginViewMessage,
                configuration: WebViewConfigurations.makeConfiguration(
                    onLoadScripts: [.findUserName, .findThemeColor, .reportLoginForm]),
                onReady: onLoginForm)
        }
        .padding()
        .onChange(of: alertMessage) { message in
            isShowingAlert = message != nil
        }
    }
}
