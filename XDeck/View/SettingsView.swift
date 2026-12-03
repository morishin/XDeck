import SwiftUI
import AppKit

@MainActor
final class SettingsModel: ObservableObject {
    @Published var draft = SettingsDraft(isColumnWidthFixed: false, columnWidth: "", videoAutoplay: true, columns: [])
    // Stored in UserDefaults rather than settings.json, but saved along with it.
    @Published var hideAds = false
    private var savedHideAds = false
    @Published var errorMessage: String?
    @Published var isShowingConflict = false
    @Published private(set) var file: SettingsFile?
    @Published private(set) var loadError: String?
    private var baseline: SettingsDraft?
    private static let hideAdsKey = "hideAds"

    init() {
        reload()
    }

    var isDirty: Bool {
        guard let baseline else { return false }
        return draft != baseline || hideAds != savedHideAds
    }

    var needsRestart: Bool {
        guard let file else { return false }
        return file.config != (try? AppConfig.launch.get())
    }

    func reload() {
        errorMessage = nil
        savedHideAds = UserDefaults.standard.bool(forKey: Self.hideAdsKey)
        hideAds = savedHideAds
        do {
            let file = try SettingsFile.load()
            self.file = file
            draft = file.draft
            baseline = draft
            loadError = nil
        } catch {
            file = nil
            baseline = nil
            loadError = error.localizedDescription
        }
    }

    /// Picks up edits made outside the app, unless that would discard unsaved changes.
    func reloadIfClean() {
        if !isDirty { reload() }
    }

    var canSaveAndRestart: Bool {
        (isDirty && draft.validationError == nil) || (!isDirty && needsRestart)
    }

    func saveAndRestart(overwritingOutsideChanges: Bool = false) {
        if isDirty, !save(overwritingOutsideChanges: overwritingOutsideChanges) { return }
        restart()
    }

    private func save(overwritingOutsideChanges: Bool) -> Bool {
        guard let file, let baseline, draft.validationError == nil else { return false }
        errorMessage = nil
        do {
            // Leave the file alone (and its formatting) if nothing in it changed.
            if draft != baseline {
                let current = try SettingsFile.load()
                // The configs differ if only a rule's CSS or JavaScript file was edited.
                if (current.data != file.data || current.config != file.config) && !overwritingOutsideChanges {
                    isShowingConflict = true
                    return false
                }
                try current.save(draft, changedFrom: baseline)
            }
            UserDefaults.standard.set(hideAds, forKey: Self.hideAdsKey)
            reload()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func resetToDefaults() {
        do {
            try SettingsFile.resetToDefaults(defaultData: AppConfig.defaultConfigData())
            UserDefaults.standard.removeObject(forKey: Self.hideAdsKey)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func openFile() {
        NSWorkspace.shared.open(AppConfig.configFileUrl)
    }

    func showInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([AppConfig.configFileUrl])
    }

    func restart() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            Task { @MainActor in
                if let error {
                    self.errorMessage = "Couldn't restart XDeck: \(error.localizedDescription)"
                } else {
                    NSApp.terminate(nil)
                }
            }
        }
    }
}

struct SettingsView: View {
    private enum SettingsTab {
        case general, columns, rules, about
    }

    @ObservedObject var model: SettingsModel
    @State private var tab = SettingsTab.general

    // The About tab has nothing to save, unless there are changes pending from the other tabs.
    private var showsFooter: Bool {
        tab != .about || model.isDirty || model.needsRestart
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.loadError != nil {
                ConfigErrorView(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TabView(selection: $tab) {
                    GeneralSettingsView(model: model)
                        .tabItem { Label("General", systemImage: "gearshape") }
                        .tag(SettingsTab.general)
                    ColumnsSettingsView(model: model)
                        .tabItem { Label("Columns", systemImage: "rectangle.split.3x1") }
                        .tag(SettingsTab.columns)
                    RulesSettingsView(model: model)
                        .tabItem { Label("Rules", systemImage: "curlybraces") }
                        .tag(SettingsTab.rules)
                    AboutView()
                        .tabItem { Label("About", systemImage: "info.circle") }
                        .tag(SettingsTab.about)
                }
                if showsFooter {
                    Divider()
                    footer
                        .padding()
                }
            }
        }
        // The code editor needs more room than the other tabs.
        .frame(width: tab == .rules ? 720 : 500, height: tab == .rules ? 620 : 480)
        .onAppear { model.reloadIfClean() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.reloadIfClean()
        }
        .background(WindowCloseGuard(hasUnsavedChanges: { model.isDirty }, discardChanges: { model.reload() }))
        .alert("The settings file was changed outside XDeck", isPresented: $model.isShowingConflict) {
            Button("Reload") { model.reload() }
            Button("Overwrite and Restart") { model.saveAndRestart(overwritingOutsideChanges: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Reload discards your changes here. Overwrite applies them on top of the new file.")
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let message = model.errorMessage ?? (model.isDirty ? model.draft.validationError : nil) {
                Text(message)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button {
                    model.openFile()
                } label: {
                    Text("settings.json")
                        .font(.footnote)
                        .underline()
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Open the settings file in an editor")
                .onHover { inside in
                    if inside {
                        NSCursor.pointingHand.push()
                    } else {
                        NSCursor.pop()
                    }
                }
                if model.needsRestart && !model.isDirty {
                    Text("Restart XDeck to apply changes.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") {
                    model.reload()
                    NSApp.keyWindow?.performClose(nil)
                }
                // Not bound to Esc while editing code, where it would discard everything typed.
                .keyboardShortcut(tab == .rules ? nil : .cancelAction)
                // Not the default button: Return in a text field shouldn't restart the app.
                Button("Save & Restart") { model.saveAndRestart() }
                    .keyboardShortcut("s")
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canSaveAndRestart)
            }
        }
    }
}

private struct GeneralSettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Picker("Theme", selection: $model.draft.theme) {
                    Text("System").tag(AppConfig.Theme.system)
                    Text("Light").tag(AppConfig.Theme.light)
                    Text("Dark").tag(AppConfig.Theme.dark)
                }
                Toggle("Show bottom bar", isOn: $model.draft.showBottomBar)
            }
            Section {
                Picker("Column width", selection: $model.draft.isColumnWidthFixed) {
                    Text("Automatic").tag(false)
                    Text("Fixed").tag(true)
                }
                .pickerStyle(.radioGroup)
                TextField("Fixed width", text: $model.draft.columnWidth)
                    .multilineTextAlignment(.trailing)
                    .disabled(!model.draft.isColumnWidthFixed)
            } footer: {
                Text("With Automatic, columns share the window width.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Hide ads", isOn: $model.hideAds)
                Toggle("Autoplay videos", isOn: $model.draft.videoAutoplay)
            }
            Section {
                LabeledContent("Reset all settings") {
                    ResetToDefaultsButton(model: model)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ColumnsSettingsView: View {
    @ObservedObject var model: SettingsModel
    @State private var selection: SettingsDraft.Column.ID?

    private var selectedIndex: Int? {
        model.draft.columns.firstIndex { $0.id == selection }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(model.draft.columns) { column in
                        VStack(alignment: .leading) {
                            Text(column.type.title)
                            if column.type == .custom {
                                Text(column.url.isEmpty ? "No URL" : column.url)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .onMove { source, destination in
                        model.draft.columns.move(fromOffsets: source, toOffset: destination)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .onDeleteCommand(perform: removeSelected)
                Divider()
                HStack(spacing: 0) {
                    Menu {
                        ForEach(AppConfig.Column.ColumnType.allCases, id: \.self) { type in
                            Button(type.title) { add(type) }
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 24)
                    .help("Add column")
                    Button(action: removeSelected) {
                        Image(systemName: "minus")
                            .foregroundStyle(selectedIndex == nil ? .tertiary : .primary)
                            .frame(width: 24, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(selectedIndex == nil)
                    .help("Remove column")
                    Spacer()
                }
                .padding(4)
            }
            .border(Color(nsColor: .separatorColor))
            .padding([.horizontal, .top], 20)

            Form {
                if let index = selectedIndex {
                    Picker("Type", selection: column(at: index).type) {
                        ForEach(AppConfig.Column.ColumnType.allCases, id: \.self) { type in
                            Text(type.title).tag(type)
                        }
                    }
                    if model.draft.columns[index].type == .custom {
                        TextField("URL", text: column(at: index).url, prompt: Text("https://x.com/i/lists/123456789"))
                    }
                } else {
                    Text("Select a column to edit it. Drag columns to reorder them.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .frame(height: 130)
        }
    }

    // Looks the column up by id on every access, so that a binding outliving its row (e.g. a text
    // field committing after the column was removed) can't go out of range.
    private func column(at index: Int) -> Binding<SettingsDraft.Column> {
        let column = model.draft.columns[index]
        return Binding(
            get: { model.draft.columns.first { $0.id == column.id } ?? column },
            set: { newValue in
                if let index = model.draft.columns.firstIndex(where: { $0.id == column.id }) {
                    model.draft.columns[index] = newValue
                }
            })
    }

    private func add(_ type: AppConfig.Column.ColumnType) {
        let column = SettingsDraft.Column(type: type, url: "")
        model.draft.columns.append(column)
        selection = column.id
    }

    private func removeSelected() {
        guard let index = selectedIndex else { return }
        model.draft.columns.remove(at: index)
        selection = model.draft.columns.isEmpty
            ? nil : model.draft.columns[min(index, model.draft.columns.count - 1)].id
    }
}

private struct ResetToDefaultsButton: View {
    @ObservedObject var model: SettingsModel
    @State private var isShowingConfirmation = false

    var body: some View {
        Button("Reset to Defaults…") { isShowingConfirmation = true }
            .alert("Reset settings to defaults?", isPresented: $isShowingConfirmation) {
                Button("Reset", role: .destructive) { model.resetToDefaults() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("All columns, rules and options return to their defaults. The current settings.json and rules are saved as settings.json.bak and rules.bak, replacing any earlier backup.")
            }
    }
}

/// Shown instead of the settings or the columns when settings.json couldn't be read.
struct ConfigErrorView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(spacing: 12) {
            Text(model.loadError == nil ? "Settings are ready" : "Failed to load settings")
                .font(.headline)
            Text(model.loadError ?? "Restart XDeck to use them.")
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
            if model.loadError == nil {
                Button("Restart Now") { model.restart() }
            } else {
                HStack {
                    Button("Open settings.json") { model.openFile() }
                    Button("Show in Finder") { model.showInFinder() }
                    Button("Reload") { model.reload() }
                }
                ResetToDefaultsButton(model: model)
            }
            if let errorMessage = model.errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            }
        }
        .padding()
        // Picks up a fix made in an editor as soon as the user comes back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.reloadIfClean()
        }
    }
}

/// Opens the settings window from a view.
struct OpenSettingsButton<Label: View>: View {
    @ViewBuilder var label: Label

    var body: some View {
        if #available(macOS 14, *) {
            SettingsLink { label }
        } else {
            Button {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            } label: {
                label
            }
        }
    }
}

extension AppConfig.Column.ColumnType {
    var title: String {
        switch self {
        case .forYou: return "For You"
        case .following: return "Following"
        case .notifications: return "Notifications"
        case .profile: return "Profile"
        case .custom: return "Custom URL"
        }
    }
}
