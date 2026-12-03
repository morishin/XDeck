import SwiftUI
import AppKit

/// Asks before closing the enclosing window while there are unsaved changes.
struct WindowCloseGuard: NSViewRepresentable {
    var hasUnsavedChanges: () -> Bool
    var discardChanges: () -> Void

    func makeCoordinator() -> Delegate { Delegate() }

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.hasUnsavedChanges = hasUnsavedChanges
        context.coordinator.discardChanges = discardChanges
        // The view isn't in a window yet during the first update.
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            context.coordinator.attach(to: window)
        }
    }

    /// Sits in front of the window's own delegate (SwiftUI's), forwarding everything to it.
    final class Delegate: NSObject, NSWindowDelegate {
        var hasUnsavedChanges: () -> Bool = { false }
        var discardChanges: () -> Void = {}
        private weak var original: NSWindowDelegate?

        func attach(to window: NSWindow) {
            guard window.delegate !== self else { return }
            original = window.delegate
            window.delegate = self
        }

        func windowShouldClose(_ window: NSWindow) -> Bool {
            guard hasUnsavedChanges() else { return original?.windowShouldClose?(window) ?? true }
            let alert = NSAlert()
            alert.messageText = "Discard unsaved changes?"
            alert.informativeText = "Your changes to the settings haven't been saved."
            alert.addButton(withTitle: "Discard Changes").hasDestructiveAction = true
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: window) { [weak self] response in
                guard response == .alertFirstButtonReturn else { return }
                self?.discardChanges()
                window.close()
            }
            return false
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || (original?.responds(to: selector) ?? false)
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            original?.responds(to: selector) == true ? original : super.forwardingTarget(for: selector)
        }
    }
}
