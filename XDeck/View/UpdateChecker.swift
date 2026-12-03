import Foundation

/// Compares the running version with the latest GitHub release.
@MainActor
final class UpdateChecker: ObservableObject {
    enum Status: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String)
        case unavailable
    }

    static let shared = UpdateChecker()
    static let latestReleaseUrl = URL(string: "https://github.com/morishin/XDeck/releases/latest")!

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0"
    }

    @Published private(set) var status: Status = .idle

    func check() async {
        guard status != .checking else { return }
        status = .checking
        var request = URLRequest(url: Self.latestReleaseUrl)
        request.httpMethod = "HEAD"

        // The latest release redirects to /releases/tag/X.Y
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let url = response.url?.absoluteString,
              let latestVersion = Self.version(from: url) else {
            status = .unavailable
            return
        }
        let isNewer = Self.currentVersion.compare(latestVersion, options: .numeric) == .orderedAscending
        status = isNewer ? .available(version: latestVersion) : .upToDate
    }

    private static func version(from url: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "/tag/([0-9]+\\.[0-9]+)"),
              let match = regex.firstMatch(in: url, range: NSRange(location: 0, length: url.utf16.count)),
              let range = Range(match.range(at: 1), in: url) else {
            return nil
        }
        return String(url[range])
    }
}
