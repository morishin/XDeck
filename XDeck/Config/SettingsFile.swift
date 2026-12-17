import Foundation

/// The editable values of settings.json.
struct SettingsDraft: Equatable {
    struct Column: Identifiable, Equatable {
        let id = UUID()
        var type: AppConfig.Column.ColumnType
        var url: String
        var ruleIDs: Set<String> = []
        /// nil for the default of the column's type.
        var refreshInterval: Int?
        /// The JSON object this column was read from, kept so that keys unknown to the app survive saving.
        var original: [String: Any] = [:]

        static func == (lhs: Column, rhs: Column) -> Bool {
            lhs.id == rhs.id && lhs.type == rhs.type && lhs.url == rhs.url && lhs.ruleIDs == rhs.ruleIDs
                && lhs.refreshInterval == rhs.refreshInterval
        }
    }

    struct Rule: Identifiable, Equatable {
        /// Also the name of the rule's directory.
        var id: String
        var name: String
        var isEnabled: Bool
        var css: String
        var js: String
        var original: [String: Any] = [:]

        static func new() -> Rule {
            Rule(id: String(UUID().uuidString.prefix(8)).lowercased(), name: "New Rule", isEnabled: true, css: "", js: "")
        }

        /// Whether the part stored in settings.json is the same.
        func hasSameMetadata(as other: Rule) -> Bool {
            id == other.id && name == other.name && isEnabled == other.isEnabled
        }

        static func == (lhs: Rule, rhs: Rule) -> Bool {
            lhs.hasSameMetadata(as: rhs) && lhs.css == rhs.css && lhs.js == rhs.js
        }
    }

    static let initialColumnWidth = 380

    var isColumnWidthFixed: Bool
    var columnWidth: String
    var videoAutoplay: Bool
    var columns: [Column]
    var rules: [Rule] = []
    var theme = AppConfig.Theme.system
    var hideAds = false

    /// Whether something other than the settings that apply right away differs.
    func requiresRestart(comparedTo other: SettingsDraft) -> Bool {
        var draft = self
        draft.theme = other.theme
        draft.hideAds = other.hideAds
        draft.isColumnWidthFixed = other.isColumnWidthFixed
        draft.columnWidth = other.columnWidth
        // Nor does moving columns around, or changing how often they refresh.
        if Self.counts(columnContents) == Self.counts(other.columnContents) {
            draft.columns = other.columns
        }
        return draft != other
    }

    var columnContents: [AppConfig.ColumnContent] {
        let definedRules = Set(rules.map(\.id))
        return columns.map {
            AppConfig.ColumnContent(type: $0.type, url: $0.url, ruleIDs: $0.ruleIDs.intersection(definedRules))
        }
    }

    /// The order that turns `running` into these columns, as indices into `running`, or nil if
    /// they aren't the same columns.
    func columnOrder(of running: [AppConfig.ColumnContent]) -> [Int]? {
        guard columns.count == running.count else { return nil }
        var unused = Array(running.indices)
        var order: [Int] = []
        for content in columnContents {
            guard let position = unused.firstIndex(where: { running[$0] == content }) else { return nil }
            order.append(unused.remove(at: position))
        }
        return order
    }

    private static func counts(_ contents: [AppConfig.ColumnContent]) -> [AppConfig.ColumnContent: Int] {
        contents.reduce(into: [:]) { $0[$1, default: 0] += 1 }
    }

    mutating func removeRule(id: Rule.ID) {
        rules.removeAll { $0.id == id }
        for index in columns.indices {
            columns[index].ruleIDs.remove(id)
        }
    }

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
        var file = try SettingsFile(data: Data(contentsOf: url))
        try file.loadRuleSources(from: AppConfig.rulesDirectoryUrl(forConfigFile: url))
        return file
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
        try Self.validate(config.rules ?? [])
        self.data = data
    }

    // Ids become directory names, so anything that could point outside the rules directory is rejected.
    private static func validate(_ rules: [AppConfig.Rule]) throws {
        var seen: Set<String> = []
        for rule in rules {
            guard rule.id.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil else {
                throw AppConfigError(
                    message: "settings.json has an invalid rule id \"\(rule.id)\". Use letters, numbers, - and _.")
            }
            // The file system is usually case-insensitive.
            guard seen.insert(rule.id.lowercased()).inserted else {
                throw AppConfigError(message: "settings.json has two rules with the id \"\(rule.id)\".")
            }
        }
    }

    private mutating func loadRuleSources(from directory: URL) throws {
        guard var rules = config.rules else { return }
        for index in rules.indices {
            let ruleDirectory = directory.appending(path: rules[index].id, directoryHint: .isDirectory)
            rules[index].css = try Self.readSource(ruleDirectory.appending(path: AppConfig.Rule.styleFileName))
            rules[index].js = try Self.readSource(ruleDirectory.appending(path: AppConfig.Rule.scriptFileName))
        }
        config.rules = rules
    }

    // A missing file is an empty one. Anything else that can't be read is an error, so that saving
    // doesn't overwrite it.
    private static func readSource(_ url: URL) throws -> String {
        guard FileManager.default.fileExists(atPath: url.path()) else { return "" }
        do {
            return try String(contentsOf: url, encoding: .utf8)
        } catch {
            let name = "rules/\(url.deletingLastPathComponent().lastPathComponent)/\(url.lastPathComponent)"
            throw AppConfigError(message: "\(name) couldn't be read as UTF-8 text.")
        }
    }

    var draft: SettingsDraft {
        let originals = json["columns"] as? [[String: Any]] ?? []
        let originalRules = json["rules"] as? [[String: Any]] ?? []
        return SettingsDraft(
            isColumnWidthFixed: config.columnWidth != nil,
            columnWidth: String(config.columnWidth ?? SettingsDraft.initialColumnWidth),
            videoAutoplay: config.videoAutoplay ?? true,
            columns: config.columns.enumerated().map { index, column in
                SettingsDraft.Column(
                    type: column.type, url: column.url ?? "", ruleIDs: Set(column.rules ?? []),
                    refreshInterval: column.refreshInterval,
                    original: originals.indices.contains(index) ? originals[index] : [:])
            },
            rules: (config.rules ?? []).enumerated().map { index, rule in
                SettingsDraft.Rule(
                    id: rule.id, name: rule.name ?? "", isEnabled: rule.enabled ?? true, css: rule.css, js: rule.js,
                    original: originalRules.indices.contains(index) ? originalRules[index] : [:])
            },
            theme: config.theme ?? .system, hideAds: config.isHidingAds)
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
        // Also written along with other changes while only an earlier version's value exists.
        let hasLegacyHideAds = config.hideAds == nil
            && UserDefaults.standard.object(forKey: AppConfig.legacyHideAdsKey) != nil
        if draft.hideAds != baseline.hideAds || hasLegacyHideAds {
            json["hideAds"] = draft.hideAds
        }
        if draft.theme != baseline.theme {
            json["theme"] = draft.theme.rawValue
        }
        let rulesChanged = !draft.rules.elementsEqual(baseline.rules) { $0.hasSameMetadata(as: $1) }
        if rulesChanged {
            json["rules"] = draft.rules.isEmpty ? nil : draft.rules.map { rule -> [String: Any] in
                var object = rule.original
                object["id"] = rule.id
                object["name"] = rule.name
                object["enabled"] = rule.isEnabled
                return object
            }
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
                // Editing an interval must leave other columns' rule references intact, even
                // if their definitions aren't in the file right now.
                if column.ruleIDs != Set(object["rules"] as? [String] ?? []) {
                    let ruleIDs = draft.rules.map(\.id).filter(column.ruleIDs.contains)
                    object["rules"] = ruleIDs.isEmpty ? nil : ruleIDs
                }
                object["refreshInterval"] = column.refreshInterval
                return object
            }
        }
        var data = try JSONSerialization.data(
            withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(Data("\n".utf8))
        return data
    }

    /// Writes what changed between `baseline` and `draft`: the rule files, then settings.json. Files
    /// without changes are left alone, and so is their formatting. The directories of removed rules
    /// are handed to `discard`.
    func save(
        _ draft: SettingsDraft, changedFrom baseline: SettingsDraft, to url: URL = AppConfig.configFileUrl,
        discard: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) throws {
        let rulesDirectory = AppConfig.rulesDirectoryUrl(forConfigFile: url)
        for rule in draft.rules {
            let previous = baseline.rules.first { $0.id == rule.id }
            let directory = rulesDirectory.appending(path: rule.id, directoryHint: .isDirectory)
            let sources = [
                (AppConfig.Rule.styleFileName, rule.css, previous?.css),
                (AppConfig.Rule.scriptFileName, rule.js, previous?.js),
            ]
            for (name, source, previousSource) in sources where source != previousSource {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try Self.write(Data(source.utf8), to: directory.appending(path: name))
            }
        }
        let newData = try data(applying: draft, changedFrom: baseline)
        if try newData != data(applying: baseline, changedFrom: baseline) {
            try Self.write(newData, to: url)
        }
        for rule in baseline.rules where !draft.rules.contains(where: { $0.id == rule.id }) {
            let directory = rulesDirectory.appending(path: rule.id, directoryHint: .isDirectory)
            if FileManager.default.fileExists(atPath: directory.path()) {
                // The rule is already gone from settings.json, so a directory left behind is harmless.
                try? discard(directory)
            }
        }
    }

    static func write(_ data: Data, to url: URL = AppConfig.configFileUrl) throws {
        // Resolve symlinks so that an atomic write doesn't replace a link with a regular file.
        try data.write(to: url.resolvingSymlinksInPath(), options: .atomic)
    }

    /// Replaces settings.json with the default settings, keeping the previous file as settings.json.bak
    /// and the previous rules as rules.bak.
    static func resetToDefaults(at url: URL = AppConfig.configFileUrl, defaultData: Data) throws {
        if FileManager.default.fileExists(atPath: url.path()) {
            try Data(contentsOf: url).write(to: url.appendingPathExtension("bak"), options: .atomic)
        }
        try write(defaultData, to: url)
        let rulesDirectory = AppConfig.rulesDirectoryUrl(forConfigFile: url)
        if FileManager.default.fileExists(atPath: rulesDirectory.path()) {
            let backup = url.deletingLastPathComponent().appending(path: "rules.bak", directoryHint: .isDirectory)
            if FileManager.default.fileExists(atPath: backup.path()) {
                try FileManager.default.removeItem(at: backup)
            }
            try FileManager.default.moveItem(at: rulesDirectory, to: backup)
        }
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
