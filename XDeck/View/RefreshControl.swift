import SwiftUI
import AppKit

/// Sits in the title bar above a column: shows how long until it refreshes, and changes how often.
struct RefreshControl: View {
    static let height: CGFloat = 20

    var columnID: Int
    var columnTitle: String
    var interval: Int
    var setInterval: (Int) -> Void
    @ObservedObject var column: ColumnRefresher.Column

    var body: some View {
        Menu {
            Text(status)
            Button("Refresh Now") { ColumnRefresher.shared.refreshNow(columnID) }
                .disabled(column.phase == .refreshing)
            Divider()
            Picker("Refresh", selection: Binding(get: { interval }, set: setInterval)) {
                RefreshIntervalOptions(current: interval)
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 5) {
                Image(nsImage: RefreshDial.image(for: isOff && column.phase != .refreshing ? nil : column.phase))
                if !isOff {
                    Text(RefreshInterval.shortTitle(interval))
                        .monospacedDigit()
                }
            }
            .frame(height: Self.height)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .font(.caption)
        .help(status)
        .accessibilityLabel("\(columnTitle) refresh")
        .accessibilityValue(status)
    }

    private var isOff: Bool { interval == RefreshInterval.never }

    private var status: String {
        switch column.phase {
        case .refreshing: return "Refreshing…"
        case _ where isOff: return "Doesn't refresh by itself"
        case .counting: return "Refreshes \(RefreshInterval.title(interval).lowercased())"
        case .held(.scrolled): return "Refreshes when you're back at the top"
        case .held(.active): return "Refreshes when you leave the column alone"
        case .held(.away): return "Refreshes when you go back to the column's page"
        case .held(.writing): return "Refreshes when you're done writing"
        case .held(.dialog): return "Refreshes when you close what's open"
        case .held(.playing): return "Refreshes when the video stops"
        case .held(.offline): return "Refreshes when you're back online"
        }
    }
}

/// The intervals to choose from, including one that was set in settings.json.
struct RefreshIntervalOptions: View {
    var current: Int

    var body: some View {
        ForEach(Set(RefreshInterval.choices + [current]).sorted(), id: \.self) { interval in
            Text(RefreshInterval.title(interval)).tag(interval)
        }
    }
}

/// A dial that fills up until the refresh, and shows a pause sign while it's held. Drawn as an image,
/// as menus don't show other views in their labels on every version of macOS.
private enum RefreshDial {
    private static let size: CGFloat = 11
    private static let lineWidth: CGFloat = 1.5

    /// `phase` is nil for a column that doesn't refresh by itself.
    static func image(for phase: ColumnRefresher.Phase?) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let circle = rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
            NSColor.black.withAlphaComponent(0.35).setStroke()
            let track = NSBezierPath(ovalIn: circle)
            track.lineWidth = lineWidth
            track.stroke()

            NSColor.black.set()
            switch phase {
            case nil:
                break
            case .counting(let progress):
                stroke(progress, of: circle)
            case .refreshing:
                stroke(1, of: circle)
                NSBezierPath(ovalIn: rect.insetBy(dx: 3.5, dy: 3.5)).fill()
            case .held:
                stroke(1, of: circle)
                for x in [3.75, 6.25] {
                    NSRect(x: x, y: 3.5, width: 1, height: 4).fill()
                }
            }
            return true
        }
        // Takes the color of the text next to it.
        image.isTemplate = true
        return image
    }

    // Clockwise from the top.
    private static func stroke(_ progress: Double, of circle: NSRect) {
        guard progress > 0 else { return }
        let arc = NSBezierPath()
        arc.appendArc(
            withCenter: NSPoint(x: circle.midX, y: circle.midY), radius: circle.width / 2,
            startAngle: 90, endAngle: 90 - 360 * progress, clockwise: true)
        arc.lineWidth = lineWidth
        arc.stroke()
    }
}
