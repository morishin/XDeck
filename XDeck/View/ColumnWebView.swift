import AppKit
import WebKit

/// A web view that passes horizontal scrolling on to the columns' scroll view when the page has
/// nowhere left to scroll in that direction.
final class ColumnWebView: WKWebView {
    private enum Target {
        case page, columns
    }

    // Whether something under the pointer can still scroll, as reported by the page.
    var pageCanScrollLeft = false
    var pageCanScrollRight = false

    // When a mouse wheel last scrolled the columns, shared because they move under the pointer.
    private static var lastColumnsWheelTime: TimeInterval = 0
    private static let wheelRunInterval: TimeInterval = 0.3

    private var gestureTarget: Target?
    // Events at the start of a gesture that don't say which way it goes yet.
    private var undecidedEvents: [NSEvent] = []

    // A web view has no window yet when it's made, and the window it's added to may have been visible
    // for long.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ColumnRefresher.shared.updateTimer()
    }

    override func scrollWheel(with event: NSEvent) {
        // A mouse wheel has no gestures. A run of horizontal events that started scrolling the columns
        // keeps doing so, even as another column arrives under the pointer.
        if event.phase.isEmpty && event.momentumPhase.isEmpty {
            let continuesRun = isHorizontal(event)
                && event.timestamp - Self.lastColumnsWheelTime < Self.wheelRunInterval
            let target = continuesRun ? .columns : target(for: event)
            if target == .columns {
                Self.lastColumnsWheelTime = event.timestamp
            }
            send(event, to: target)
            return
        }
        if event.phase.contains(.mayBegin) || event.phase.contains(.began) {
            if event.phase.contains(.mayBegin) { undecidedEvents = [] }
            gestureTarget = nil
        }
        // A gesture, including its momentum, stays with the target chosen when it started moving.
        if let gestureTarget {
            send(event, to: gestureTarget)
            return
        }
        let isMoving = event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0
        let isOver = event.phase.contains(.ended) || event.phase.contains(.cancelled)
        undecidedEvents.append(event)
        guard isMoving || isOver else { return }
        let target = isMoving ? target(for: event) : .page
        gestureTarget = isOver ? nil : target
        undecidedEvents.forEach { send($0, to: target) }
        undecidedEvents = []
    }

    private func target(for event: NSEvent) -> Target {
        guard isHorizontal(event), canScrollColumns else { return .page }
        // A positive delta reveals what's on the left.
        return (event.scrollingDeltaX > 0 ? pageCanScrollLeft : pageCanScrollRight) ? .page : .columns
    }

    private func isHorizontal(_ event: NSEvent) -> Bool {
        abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
    }

    private var canScrollColumns: Bool {
        guard let scrollView = enclosingScrollView, let content = scrollView.documentView else { return false }
        return content.frame.width > scrollView.contentView.bounds.width + 1
    }

    private func send(_ event: NSEvent, to target: Target) {
        if target == .columns, let scrollView = enclosingScrollView {
            scrollView.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}
