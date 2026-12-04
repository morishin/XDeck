import SwiftUI
import AppKit

/// Covers the window while XDeck starts, so that the pages don't show up half loaded one by one.
struct LoadingCover: View {
    // How long until the user can skip the cover, and until it gives up waiting by itself.
    private static let skippableAfter: UInt64 = 3
    private static let removedAfter: UInt64 = 30

    var progress: Double
    // What is being waited for.
    var status: String
    var detail: String
    var background: Color
    var skip: () -> Void

    @State private var isSkippable = false

    var body: some View {
        VStack(spacing: 20) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            VStack(spacing: 8) {
                ProgressView(value: progress)
                    .frame(width: 180)
                    .animation(.easeOut(duration: 0.4), value: progress)
                Text(status)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundColor(.secondary)
                // Tells which column is the slow one.
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.center)
                    .frame(width: 360)
            }
            Button("Show Now", action: skip)
                .buttonStyle(.link)
                .opacity(isSkippable ? 1 : 0)
                .disabled(!isSkippable)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(background)
        // Also keeps clicks from reaching the pages underneath.
        .contentShape(Rectangle())
        .ignoresSafeArea()
        .task {
            do {
                try await Task.sleep(nanoseconds: Self.skippableAfter * 1_000_000_000)
                withAnimation { isSkippable = true }
                try await Task.sleep(nanoseconds: (Self.removedAfter - Self.skippableAfter) * 1_000_000_000)
                skip()
            } catch {
                // The cover is gone.
            }
        }
    }
}
