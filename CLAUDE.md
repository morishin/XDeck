# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

XDeck is a native macOS desktop app — a TweetDeck-style X/Twitter client with ad-blocking. It renders X.com inside WKWebView columns and injects JavaScript to customize the UI (hide ads, detect themes, extract usernames).

## Build & Run

- **Open in Xcode**: `open XDeck.xcodeproj`
- **Build**: `xcodebuild -scheme XDeck -configuration Debug build` (or Cmd+B in Xcode)
- **Run**: Cmd+R in Xcode
- **Deployment target**: macOS 13.3+
- **No external dependencies** — uses only Apple frameworks (SwiftUI, WebKit, AppKit)
- **No test targets** exist in the project

## Architecture

MVVM pattern with JavaScript injection for web content manipulation.

### Key flows

1. **Login**: `XDeckApp` → `LoginView` (WKWebView on x.com/login) → on successful login, username is extracted via JS and stored in `@AppStorage`
2. **Main UI**: `ContentView` manages a horizontal `ScrollView` of `WebView` columns, each loading a different X.com URL based on `AppConfig`
3. **JS Injection**: `WebViewConfigurations` builds `WKWebViewConfiguration` with multiple `WKUserScript`s injected at document end — handles ad hiding, theme detection, UI element removal, and message passing back to Swift via `WKScriptMessageHandler`

### Important files

- `XDeck/XDeckApp.swift` — App entry point, loads config
- `XDeck/View/ContentView.swift` — Multi-column layout, keyboard shortcuts, toolbar
- `XDeck/View/WebView.swift` — `NSViewRepresentable` WKWebView wrapper with custom user agent
- `XDeck/View/LoadingCover.swift` — Covers the window at launch until the columns are ready (`reportColumnReady` in `WebViewConfigurations`)
- `XDeck/View/ColumnWebView.swift` — Passes horizontal scrolling on to the columns when the page can't scroll further
- `XDeck/View/ColumnRefresher.swift` — Automatic refresh: one timer for all columns, when a column has to wait, and the in-page refresh on X (falls back to loading the page)
- `XDeck/View/RefreshControl.swift` — The dial and menu above each column
- `XDeck/View/ExternalLinks.swift` — X links from other apps (`open -a`, `xdeck://`), shown in the leftmost X column. `XDeck/Info.plist` declares the scheme
- `XDeck/WebViewConfigurations.swift` — All JavaScript injection logic (ad blocking, theme detection, username extraction)
- `XDeck/Config/AppConfig.swift` — JSON config model (`~/.config/XDeck/settings.json`)
- `XDeck/Config/SettingsFile.swift` — Reading and writing `settings.json` (keeps keys the app doesn't know about)
- `XDeck/View/ViewCommands.swift` — View menu (zoom, refresh, fit window)
- `XDeck/View/LiveSettings.swift` — Settings that apply without a restart (theme, column width, Hide ads, column order, refresh intervals), previewed while editing
- `XDeck/View/SettingsView.swift` — Settings window (⌘,)
- `XDeck/View/RulesSettingsView.swift` — Rules tab (custom CSS / JavaScript per column) and its code editor
- `XDeck/View/AboutView.swift` — About tab (version, update check, links)
- `XDeck/View/UpdateChecker.swift` — Latest release check, shared by the title bar (`UpdateButton.swift`) and the About tab
- `XDeck/View/WindowCloseGuard.swift` — Confirms closing the settings window with unsaved changes

### Configuration

User settings live at `~/.config/XDeck/settings.json`. Schema at `~/.config/XDeck/schema.json`. Custom CSS / JavaScript rules are listed in `rules` (columns refer to them by id); their code is in `~/.config/XDeck/rules/<id>/style.css` and `script.js`. Column types: `forYou`, `following`, `notifications`, `profile`, `custom` (arbitrary URL).

## public/

Static landing page website — separate from the macOS app. Not part of the Xcode build.

## Release

Releases are built by `.github/workflows/release.yml`, triggered by pushing a tag. The workflow creates the GitHub Release as a **draft**; publish it by hand after checking it.

- **Tag format**: plain `MAJOR.MINOR` (e.g. `3.2`), **no `v` prefix**. This exact format is depended on by:
  - The Homebrew Cask formula (`xdeck.rb` in `Homebrew/homebrew-cask`), whose `url` is `releases/download/#{version}/XDeck-#{version}.zip`
  - The in-app update check in `XDeck/View/UpdateChecker.swift`, which parses `/tag/([0-9]+\.[0-9]+)` from the redirect URL of `releases/latest`
- **Runner requirement**: the workflow builds on `macos-26` with Xcode 26 explicitly selected. `XDeck/XDeck.icon` uses the Icon Composer (`.icon`) format introduced in Xcode 26 — older Xcode versions copy it as a plain resource instead of compiling it into the app icon, silently shipping an app with no icon (this happened with the 3.1 release). Don't downgrade the runner/Xcode version without re-verifying the icon compiles.
- **Signing/notarization**: Developer ID Application cert (Team ID `4GERXBURZN`), notarized via `notarytool`, stapled, then zipped as `XDeck-{version}.zip` and attached to a draft GitHub Release via `gh release create --draft`.
- **Required repo secrets**: `BUILD_CERTIFICATE_BASE64`, `P12_PASSWORD`, `KEYCHAIN_PASSWORD`, `APPLE_ID`, `APPLE_APP_PASSWORD`, `APPLE_TEAM_ID` (same Apple Developer account/cert as the `Voxt` project).
- **Homebrew Cask**: no manual bump needed. The cask has no `livecheck` block, so Homebrew falls back to its default `Git` strategy (lists tags via `git ls-remote`), which correctly picks up these version tags. Because the tag is public while the release is still a draft, a BrewTestBot run in between can't download `XDeck-X.Y.zip` and skips the bump; it succeeds on a later run once the release is published. BrewTestBot periodically opens a PR to `Homebrew/homebrew-cask` bumping `version`/`sha256` — just review and merge it (or run `brew bump-cask-pr --version=X.Y xdeck` to trigger it immediately).

To release: first set `MARKETING_VERSION` in `project.pbxproj` to the new version and merge that into `main`, then `git tag X.Y && git push origin X.Y`. The CI build takes the version from the tag, but development builds show `MARKETING_VERSION`, and a stale one makes them offer an update. After the workflow finishes, check the draft release and publish it (`gh release edit X.Y --draft=false`).
