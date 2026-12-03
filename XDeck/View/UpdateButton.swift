import SwiftUI

/// The version number in the bottom bar, with an Update button when a newer release exists.
struct UpdateButton: View {
    @ObservedObject private var checker = UpdateChecker.shared
    @Environment(\.openURL) private var openURL

    private static var isDebug: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    private var versionLabel: String {
        "v\(UpdateChecker.currentVersion)" + (Self.isDebug ? " (dev)" : "")
    }

    var body: some View {
        HStack {
            if case .available(let version) = checker.status {
                Text("\(versionLabel) (v\(version) is available)")
                Button {
                    openURL(UpdateChecker.latestReleaseUrl)
                } label: {
                    Text("Update")
                        .foregroundStyle(.white)
                }
                .buttonStyle(.borderedProminent)
                .tint(.accentColor)
                .onHover { inside in
                    if inside {
                        NSCursor.pointingHand.push()
                    } else {
                        NSCursor.pop()
                    }
                }
            } else {
                Text(versionLabel)
            }
        }
        .task { await checker.check() }
    }
}

#Preview {
    UpdateButton().frame(maxWidth: .infinity)
}
