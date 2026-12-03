import Foundation

/// The editable values of settings.json.
struct SettingsDraft: Equatable {
    struct Column: Identifiable, Equatable {
        let id = UUID()
        var type: AppConfig.Column.ColumnType
        var url: String
        /// The JSON object this column was read from, kept so that keys unknown to the app survive saving.
        var original: [String: Any] = [:]

        static func == (lhs: Column, rhs: Column) -> Bool {
            lhs.id == rhs.id && lhs.type == rhs.type && lhs.url == rhs.url
        }
    }

    static let initialColumnWidth = 380

    var isColumnWidthFixed: Bool
    var columnWidth: String
    var videoAutoplay: Bool
    var columns: [Column]

    var fixedColumnWidth: Int? {
        isColumnWidthFixed ? Int(columnWidth.trimmingCharacters(in: .whitespaces)) : nil
    }

    var validationError: String? {
        if isColumnWidthFixed, (fixedColumnWidth ?? 0) <= 0 {
            return "Column width must be a positive whole number."
        }
        if columns.isEmpty {
            return "Add at least one column."
        }
        for (index, column) in columns.enumerated() where column.type == .custom {
            guard let url = URL(string: column.url), ["http", "https"].contains(url.scheme), url.host() != nil else {
                return "Column \(index + 1) needs a URL starting with https://"
            }
        }
        return nil
    }
}

/// A snapshot of settings.json. The file stays the source of truth: saving only changes the keys
/// that were edited, so hand-written content the app doesn't know about is preserved.
struct SettingsFile {
    var data: Data
    var json: [String: Any]
    var config: AppConfig

    static func load(from url: URL = AppConfig.configFileUrl) throws -> SettingsFile {
        if url == AppConfig.configFileUrl {
            try AppConfig.createConfigFileIfNotExist()
        }
        return try SettingsFile(data: Data(contentsOf: url))
    }

    init(data: Data) throws {
        do {
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw AppConfigError(message: "settings.json must contain a JSON object.")
            }
            self.json = json
        } catch let error as NSError where error.domain == NSCocoaErrorDomain {
            let detail = error.userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription
            throw AppConfigError(message: "settings.json is not valid JSON. \(detail)")
        }
        do {
            config = try JSONDecoder().decode(AppConfig.self, from: data)
        } catch let error as DecodingError {
            throw AppConfigError(message: Self.describe(error))
        }
        self.data = data
    }

    var draft: SettingsDraft {
        let originals = json["columns"] as? [[String: Any]] ?? []
        return SettingsDraft(
            isColumnWidthFixed: config.columnWidth != nil,
            columnWidth: String(config.columnWidth ?? SettingsDraft.initialColumnWidth),
            videoAutoplay: config.videoAutoplay ?? true,
            columns: config.columns.enumerated().map { index, column in
                SettingsDraft.Column(
                    type: column.type, url: column.url ?? "",
                    original: originals.indices.contains(index) ? originals[index] : [:])
            })
    }

    /// Applies what changed between `baseline` and `draft` to this file's contents.
    func data(applying draft: SettingsDraft, changedFrom baseline: SettingsDraft) throws -> Data {
        var json = json
        if draft.fixedColumnWidth != baseline.fixedColumnWidth {
            json["columnWidth"] = draft.fixedColumnWidth
        }
        if draft.videoAutoplay != baseline.videoAutoplay {
            json["videoAutoplay"] = draft.videoAutoplay
        }
        if draft.columns != baseline.columns {
            json["columns"] = draft.columns.map { column -> [String: Any] in
                var object = column.original
                object["type"] = column.type.rawValue
                if column.type == .custom {
                    object["url"] = column.url
                } else if column.original["type"] as? String == AppConfig.Column.ColumnType.custom.rawValue {
                    object["url"] = nil
                }
                return object
            }
        }
        var data = try JSONSerialization.data(
            withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(Data("\n".utf8))
        return data
    }

    static func write(_ data: Data, to url: URL = AppConfig.configFileUrl) throws {
        // Resolve symlinks so that an atomic write doesn't replace a link with a regular file.
        try data.write(to: url.resolvingSymlinksInPath(), options: .atomic)
    }

    /// Replaces settings.json with the default settings, keeping the previous file as settings.json.bak.
    static func resetToDefaults(at url: URL = AppConfig.configFileUrl, defaultData: Data) throws {
        if FileManager.default.fileExists(atPath: url.path()) {
            try Data(contentsOf: url).write(to: url.appendingPathExtension("bak"), options: .atomic)
        }
        try write(defaultData, to: url)
    }

    private static func describe(_ error: DecodingError) -> String {
        func path(_ keys: [CodingKey]) -> String {
            keys.reduce("") { result, key in
                if let index = key.intValue { return "\(result)[\(index)]" }
                return result.isEmpty ? key.stringValue : "\(result).\(key.stringValue)"
            }
        }
        switch error {
        case .keyNotFound(let key, let context):
            return "settings.json is missing \"\(path(context.codingPath + [key]))\"."
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            return "settings.json has a value of the wrong type at \"\(path(context.codingPath))\"."
        case .dataCorrupted(let context):
            if context.codingPath.last?.stringValue == "type" {
                let types = AppConfig.Column.ColumnType.allCases.map(\.rawValue).joined(separator: ", ")
                return "settings.json has an unknown column type at \"\(path(context.codingPath))\". Valid types: \(types)."
            }
            return "settings.json has an invalid value at \"\(path(context.codingPath))\"."
        @unknown default:
            return "settings.json could not be read."
        }
    }
}
