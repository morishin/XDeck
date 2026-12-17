import Foundation

struct AppConfigError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

struct AppConfig: Decodable, Equatable {
    static let sideHeaderWidth: CGFloat = 68
    static let defaultWindowWidth: CGFloat = 1280
    static let defaultWindowHeight: CGFloat = 900

    var columnWidth: Int?
    var videoAutoplay: Bool?
    var theme: Theme?
    var hideAds: Bool?
    var columns: [Column]
    var rules: [Rule]?

    enum Theme: String, Decodable, CaseIterable {
        case system, light, dark
    }

    /// Custom CSS and JavaScript. The columns list the ids of the rules applied to them.
    struct Rule: Decodable, Equatable {
        var id: String
        var name: String?
        var enabled: Bool?
        // Read from the files in the rule's directory, not from settings.json.
        var css = ""
        var js = ""

        static let styleFileName = "style.css"
        static let scriptFileName = "script.js"

        private enum CodingKeys: String, CodingKey {
            case id, name, enabled
        }
    }

    /// Where Hide ads was stored before it moved to settings.json.
    static let legacyHideAdsKey = "hideAds"

    /// Until settings.json has the key, the value stored by earlier versions is used.
    var isHidingAds: Bool {
        hideAds ?? UserDefaults.standard.bool(forKey: Self.legacyHideAdsKey)
    }

    /// The configuration without the settings that apply right away, which include the order of
    /// the columns and how often they refresh.
    var restartRequiringPart: AppConfig {
        var config = self
        config.theme = nil
        config.hideAds = nil
        config.columnWidth = nil
        let definedRules = Set((rules ?? []).map(\.id))
        config.columns = columnContents.map { content in
            Column(type: content.type, url: content.url, rules: content.ruleIDs.intersection(definedRules).sorted())
        }
        .sorted { String(describing: $0) < String(describing: $1) }
        return config
    }

    var columnContents: [ColumnContent] {
        let definedRules = Set((rules ?? []).map(\.id))
        return columns.map {
            ColumnContent(type: $0.type, url: $0.url, ruleIDs: Set($0.rules ?? []).intersection(definedRules))
        }
    }

    /// What a column shows, wherever it is.
    struct ColumnContent: Hashable {
        var type: Column.ColumnType
        var url: String?
        var ruleIDs: Set<String>

        init(type: Column.ColumnType, url: String?, ruleIDs: Set<String>) {
            self.type = type
            // Only custom columns use it.
            self.url = type == .custom ? url ?? "" : nil
            self.ruleIDs = ruleIDs
        }
    }

    /// The enabled rules applied to a column, in the order they're listed.
    func rules(for column: Column) -> [Rule] {
        let ids = Set(column.rules ?? [])
        return (rules ?? []).filter { ($0.enabled ?? true) && ids.contains($0.id) }
    }

    struct Column: Decodable, Equatable {
        enum ColumnType: String, Decodable, CaseIterable {
            case forYou
            case following
            case notifications
            case profile
            case custom
        }

        var type: ColumnType
        var url: String?
        var rules: [String]?
        /// Seconds between automatic refreshes, 0 for never. Without it, the type's default applies.
        var refreshInterval: Int?

        var isXColumn: Bool {
            switch type {
            case .following, .forYou, .notifications, .profile:
                return true
            case .custom:
                if let url = url.flatMap({ URL(string: $0)}), ["x.com", "twitter.com"].contains(url.host()) {
                    return true
                }
                return false
            }
        }
    }

    static let configDirectoryUrl = FileManager.default.homeDirectoryForCurrentUser.appending(components: ".config", "XDeck")
    static let configFileUrl = configDirectoryUrl.appending(path: "settings.json")
    static func rulesDirectoryUrl(forConfigFile url: URL = configFileUrl) -> URL {
        url.deletingLastPathComponent().appending(path: "rules", directoryHint: .isDirectory)
    }
    private static let configSchemaFileUrl = configDirectoryUrl.appending(path: "schema.json")

    // The configuration the app started with. Apart from those in LiveSettings, changes to settings.json
    // apply after a restart.
    static let launch: Result<AppConfig, Error> = Result { try SettingsFile.load().config }

    static func defaultConfigData() throws -> Data {
        guard let path = Bundle.main.path(forResource: "settings", ofType: "json"),
              let data = try? Data(contentsOf: URL(filePath: path))
        else { throw AppConfigError(message: "The default settings are missing from the app.") }
        return data
    }

    static func createConfigFileIfNotExist() throws {
        try FileManager.default.createDirectory(at: configDirectoryUrl, withIntermediateDirectories: true)

        // Create settings.json if not exists
        if !FileManager.default.fileExists(atPath: configFileUrl.path()) {
            try defaultConfigData().write(to: configFileUrl)
        }

        // Create or Update schema.json
        guard let schemaFile = Bundle.main.path(forResource: "schema", ofType: "json"),
              let schemaData = try? Data(contentsOf: URL(filePath: schemaFile))
        else { throw AppConfigError(message: "schema.json is missing from the app.") }
        try schemaData.write(to: configSchemaFileUrl)
    }
}
