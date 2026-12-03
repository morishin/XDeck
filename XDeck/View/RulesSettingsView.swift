import SwiftUI
import AppKit

struct RulesSettingsView: View {
    @ObservedObject var model: SettingsModel
    @State private var selection: SettingsDraft.Rule.ID?

    private var selectedRule: SettingsDraft.Rule? {
        model.draft.rules.first { $0.id == selection }
    }

    var body: some View {
        HStack(spacing: 16) {
            ruleList
                .frame(width: 180)
            if let rule = selectedRule {
                // Recreated for each rule, so that undo in the editor doesn't carry over to another one.
                RuleEditor(model: model, rule: binding(for: rule))
                    .id(rule.id)
            } else {
                Text(model.draft.rules.isEmpty
                    ? "Add a rule to apply your own CSS or JavaScript to columns."
                    : "Select a rule to edit it.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(20)
        .onAppear { selection = selection ?? model.draft.rules.first?.id }
    }

    private var ruleList: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(model.draft.rules) { rule in
                    Text(rule.name.isEmpty ? "Untitled Rule" : rule.name)
                        .foregroundStyle(rule.isEnabled ? .primary : .secondary)
                        .lineLimit(1)
                        .padding(.vertical, 2)
                }
                .onMove { source, destination in
                    model.draft.rules.move(fromOffsets: source, toOffset: destination)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .onDeleteCommand(perform: removeSelected)
            Divider()
            HStack(spacing: 0) {
                Button(action: add) {
                    Image(systemName: "plus")
                        .frame(width: 24, height: 16)
                        .contentShape(Rectangle())
                }
                .help("Add rule")
                Button(action: removeSelected) {
                    Image(systemName: "minus")
                        .foregroundStyle(selectedRule == nil ? .tertiary : .primary)
                        .frame(width: 24, height: 16)
                        .contentShape(Rectangle())
                }
                .disabled(selectedRule == nil)
                .help("Remove rule")
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(4)
        }
        .border(Color(nsColor: .separatorColor))
    }

    // Looks the rule up by id on every access, so that a binding outliving its row can't go out of range.
    private func binding(for rule: SettingsDraft.Rule) -> Binding<SettingsDraft.Rule> {
        Binding(
            get: { model.draft.rules.first { $0.id == rule.id } ?? rule },
            set: { newValue in
                if let index = model.draft.rules.firstIndex(where: { $0.id == rule.id }) {
                    model.draft.rules[index] = newValue
                }
            })
    }

    private func add() {
        let rule = SettingsDraft.Rule.new()
        model.draft.rules.append(rule)
        selection = rule.id
    }

    private func removeSelected() {
        guard let index = model.draft.rules.firstIndex(where: { $0.id == selection }) else { return }
        model.draft.removeRule(id: model.draft.rules[index].id)
        selection = model.draft.rules.isEmpty
            ? nil : model.draft.rules[min(index, model.draft.rules.count - 1)].id
    }
}

private struct RuleEditor: View {
    private enum Language: String, CaseIterable {
        case css = "CSS"
        case javaScript = "JavaScript"
    }

    @ObservedObject var model: SettingsModel
    @Binding var rule: SettingsDraft.Rule
    @State private var language = Language.css

    private var directory: URL {
        AppConfig.rulesDirectoryUrl().appending(path: rule.id, directoryHint: .isDirectory)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Name", text: $rule.name)
                    .textFieldStyle(.roundedBorder)
                Toggle("Enabled", isOn: $rule.isEnabled)
            }
            GroupBox("Apply to columns") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(model.draft.columns.enumerated()), id: \.element.id) { index, column in
                            Toggle(isOn: isApplied(to: column.id)) {
                                Text(title(of: column, at: index))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 100)
            }
            Picker("Language", selection: $language) {
                ForEach(Language.allCases, id: \.self) { language in
                    Text(language.rawValue).tag(language)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .frame(maxWidth: .infinity)
            CodeEditor(text: language == .css ? $rule.css : $rule.js)
                .id(language)
                .border(Color(nsColor: .separatorColor))
            if language == .css {
                Text("Stays applied to the checked columns.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Label(
                    "Runs once each time a column loads, inside your logged-in X page. Don't paste code you don't understand: it can take over your account.",
                    systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The files exist once the rule has been saved.
            if FileManager.default.fileExists(atPath: directory.path()) {
                Button("Show Files in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([directory])
                }
                .buttonStyle(.link)
                .font(.footnote)
            }
        }
    }

    private func isApplied(to columnID: SettingsDraft.Column.ID) -> Binding<Bool> {
        Binding(
            get: { model.draft.columns.first { $0.id == columnID }?.ruleIDs.contains(rule.id) ?? false },
            set: { isOn in
                guard let index = model.draft.columns.firstIndex(where: { $0.id == columnID }) else { return }
                if isOn {
                    model.draft.columns[index].ruleIDs.insert(rule.id)
                } else {
                    model.draft.columns[index].ruleIDs.remove(rule.id)
                }
            })
    }

    private func title(of column: SettingsDraft.Column, at index: Int) -> String {
        let title = "\(index + 1). \(column.type.title)"
        return column.type == .custom && !column.url.isEmpty ? "\(title) (\(column.url))" : title
    }
}

/// A plain monospaced text view. SwiftUI's TextEditor applies the system's text substitutions, which
/// would turn the quotes in code into curly ones.
private struct CodeEditor: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        textView.delegate = context.coordinator
        textView.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.string = text
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let textView = scrollView.documentView as? NSTextView, textView.string != text else { return }
        textView.string = text
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
        }
    }
}
