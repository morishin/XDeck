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
    var columns: [Column]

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
    private static let configSchemaFileUrl = configDirectoryUrl.appending(path: "schema.json")

    // The configuration the app is running with. Changes to settings.json apply after a restart.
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
