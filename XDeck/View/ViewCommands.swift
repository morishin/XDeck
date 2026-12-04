import SwiftUI

/// What the View menu asks the columns to do.
@MainActor
final class ViewActions: ObservableObject {
    static let shared = ViewActions()

    @Published var refreshSwitch = false
    @Published var fitWindowRequestToken = 0
}

struct ViewCommands: Commands {
    @ObservedObject private var liveSettings = LiveSettings.shared
    @AppStorage("pageZoom") private var pageZoom: Double = 1

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Button("Zoom In") { pageZoom += 0.2 }
                .keyboardShortcut("+")
            Button("Zoom Out") { pageZoom -= 0.2 }
                .keyboardShortcut("-")
            Button("Reset Zoom") { pageZoom = 1 }
                .keyboardShortcut(".")
            Divider()
            Button("Refresh") { ViewActions.shared.refreshSwitch.toggle() }
                .keyboardShortcut("r")
            if liveSettings.columnWidth != nil {
                Button("Fit Window") { ViewActions.shared.fitWindowRequestToken += 1 }
                    .keyboardShortcut("f")
            }
            Divider()
        }
    }
}
