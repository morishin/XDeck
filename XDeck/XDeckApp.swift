import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    // SwiftUI persists the window frame to UserDefaults under an
    // auto-generated "NSWindow Frame ..." key and restores it on every launch, which
    // overrides `.defaultSize` and makes the configured columnWidth-based initial size
    // unreliable. Clearing it before the window is created keeps the initial size
    // deterministic and driven by the current config on every launch.
    func applicationWillFinishLaunching(_ notification: Notification) {
        // nil follows the system. The web views take their theme from this too.
        NSApp.appearance = (try? AppConfig.launch.get())?.theme?.appearance
        preferOverlayScrollBars()

        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("NSWindow Frame ") {
            defaults.removeObject(forKey: key)
        }
    }

    // Shows scroll bars only while scrolling, even with a mouse connected, unless the user chose to
    // always show them. AppleShowScrollBars is the key behind that system setting, and a value in
    // the app's own defaults overrides it for XDeck, web views included.
    private func preferOverlayScrollBars() {
        let key = "AppleShowScrollBars"
        let defaults = UserDefaults.standard
        let systemValue = defaults.persistentDomain(forName: UserDefaults.globalDomain)?[key] as? String
        if systemValue == "Always" {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set("WhenScrolling", forKey: key)
        }
    }

    // Links from `open -a XDeck <url>`, xdeck:// URLs, and apps that route links.
    func application(_ application: NSApplication, open urls: [URL]) {
        ExternalLinks.shared.open(urls)
        application.activate(ignoringOtherApps: true)
        // The window may have been closed with ⌘W.
        application.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.makeKeyAndOrderFront(nil)
    }

    // Without this, macOS restores the window frame from the previous launch, which
    // overrides `.defaultSize` and makes the configured columnWidth-based initial size unreliable.
    func applicationShouldRestoreApplicationState(_ app: NSApplication) -> Bool { false }
    func applicationShouldSaveApplicationState(_ app: NSApplication) -> Bool { false }

    // Keeps the app running after ⌘W so that reopening the window from the Dock restores it as it was.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

private extension AppConfig.Theme {
    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

@main
struct XDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var settingsModel = SettingsModel()

    var body: some Scene {
        // Not WindowGroup, which discards a window's views (and so the web views) when it's closed.
        Window("XDeck", id: "main") {
            switch AppConfig.launch {
            case .success(let appConfig):
                ContentView(appConfig: appConfig)
            case .failure:
                ConfigErrorView(model: settingsModel)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .windowStyle(.hiddenTitleBar)
        // A rough starting size shown before login and before the actual column content has
        // rendered. ContentView resizes the window to fit the real rendered content width once
        // it's known, since the exact fit can't be computed in advance (WebView/scrollbar
        // rendering introduces small, hard-to-predict width differences).
        .defaultSize(width: AppConfig.defaultWindowWidth, height: AppConfig.defaultWindowHeight)
        .commands {
            ViewCommands(canFitWindow: (try? AppConfig.launch.get())?.columnWidth != nil)
        }

        Settings {
            SettingsView(model: settingsModel)
        }
    }
}
