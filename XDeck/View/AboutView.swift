import SwiftUI
import AppKit

/// The About tab of the settings window.
struct AboutView: View {
    @ObservedObject private var checker = UpdateChecker.shared

    /// `applicationIconImage` can be a placeholder with the `.icon` format, so read the bundled `.icns`.
    private static var appIconImage: NSImage {
        if let name = Bundle.main.infoDictionary?["CFBundleIconFile"] as? String,
           let url = Bundle.main.url(forResource: name, withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSApp.applicationIconImage
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: Self.appIconImage)
                .resizable()
                .frame(width: 96, height: 96)

            VStack(spacing: 4) {
                Text("XDeck")
                    .font(.title.bold())
                Text("Version \(UpdateChecker.currentVersion)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            updateSection

            Divider()

            VStack(spacing: 12) {
                LabeledContent("Author") {
                    Link("morishin", destination: URL(string: "https://github.com/morishin")!)
                }
                .frame(maxWidth: 240)

                HStack {
                    Link(destination: URL(string: "https://github.com/morishin/XDeck")!) {
                        Label {
                            Text("GitHub")
                        } icon: {
                            GitHubIcon()
                                .frame(width: 14, height: 14)
                        }
                    }
                    Link(destination: URL(string: "https://github.com/sponsors/morishin?frequency=one-time")!) {
                        Label("Buy me a coffee", systemImage: "cup.and.saucer.fill")
                    }
                }
                .buttonStyle(.bordered)
            }

            Spacer()
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await checker.check() }
    }

    @ViewBuilder
    private var updateSection: some View {
        switch checker.status {
        case .idle:
            checkButton
        case .checking:
            ProgressView("Checking…")
                .controlSize(.small)
        case .upToDate:
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Up to date")
                    .foregroundStyle(.secondary)
                checkButton
                    .buttonStyle(.link)
            }
            .font(.callout)
        case .available(let version):
            Link(destination: UpdateChecker.latestReleaseUrl) {
                Label("Version \(version) Available", systemImage: "arrow.down.circle.fill")
            }
            .buttonStyle(.borderedProminent)
        case .unavailable:
            HStack(spacing: 6) {
                Text("Couldn't check for updates")
                    .foregroundStyle(.secondary)
                Button("Retry") {
                    Task { await checker.check() }
                }
                .buttonStyle(.link)
            }
            .font(.callout)
        }
    }

    private var checkButton: some View {
        Button("Check for Updates") {
            Task { await checker.check() }
        }
    }
}
