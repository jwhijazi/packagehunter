import AppKit
import PackageHunterKit
import SwiftUI

/// The Settings window (Command-Comma). One tab per topic, at most about
/// six. Each tab is a grouped Form that sizes to its content, so the
/// window grows to fit and shows no scroll bar it does not need.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.settingsTab) {
            ForEach(SettingsTab.allCases) { tab in
                page(tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .noInitialFocus()
    }

    @ViewBuilder
    private func page(_ tab: SettingsTab) -> some View {
        Form {
            switch tab {
            case .general: GeneralSettings()
            case .appearance: AppearanceSettings()
            case .folders: FoldersSettings()
            case .ai: AISettings()
            }
        }
        .formStyle(.grouped)
        .fitsContent()
        .frame(width: 520)
    }
}

/// The Settings tabs. Snapshot mode walks through every case.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general, appearance, folders, ai

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .folders: "Folders"
        case .ai: "AI"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .folders: "folder"
        case .ai: "sparkles"
        }
    }
}

/// Custom scan folders (S-039): extra places the scanner looks for
/// commands and Swift packages, on top of the built-in locations.
struct FoldersSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section("Custom Scan Folders") {
            if model.customFolders.isEmpty {
                Text("No custom folders.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.customFolders, id: \.self) { path in
                    HStack(spacing: Space.sm) {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                        Text(path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(path)
                        Spacer(minLength: Space.sm)
                        Button(role: .destructive) { model.removeCustomFolder(path) } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove folder from the list")
                        .accessibilityLabel("Remove \(path) from the list")
                    }
                }
            }
            Text("PackageHunter also scans these folders for commands and Swift packages.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Add Folder…") { chooseFolders() }
        }
    }

    private func chooseFolders() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        if panel.runModal() == .OK {
            for url in panel.urls {
                model.addCustomFolder(url.path)
            }
        }
    }
}

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Section("Menu Bar") {
            Toggle("Show in menu bar", isOn: $model.showMenuBarItem)
        }
    }
}

/// Ask AI settings (S-066): off by default. The provider picker
/// covers Apple Intelligence on-device, the major cloud APIs,
/// local Ollama/LM Studio, and any custom OpenAI-compatible
/// endpoint. API keys live in the Keychain, one per provider.
struct AISettings: View {
    @Environment(AppModel.self) private var model
    @State private var keyDraft = ""
    @State private var testResult: String?
    @State private var isTesting = false

    var body: some View {
        @Bindable var model = model
        Section("Ask AI") {
            Toggle("Enable Ask AI", isOn: $model.aiEnabled)
            Text("When on, Ask AI explains the selected package in a side pane. It never installs, updates, or removes anything — its suggestions are buttons that use PackageHunter's normal confirmations.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear { keyDraft = AIKeychain.key(for: model.aiProviderKind) ?? "" }
        .onChange(of: model.aiProviderKind) { _, kind in
            keyDraft = AIKeychain.key(for: kind) ?? ""
            testResult = nil
        }
        if model.aiEnabled {
            Section("Provider") {
                Picker("Provider", selection: $model.aiProviderKind) {
                    ForEach(AIProviderKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                providerFields
            }
            Section("Privacy") {
                Text("What is sent, per question: the JSON shown by the pane's “What's shared” button (package name, source, versions, size, license, runtime, dependents and dependencies from PackageHunter's own data, and paths with your home folder shown as ~), your question, and — for update questions only — recent release notes fetched from the package's repository. No file contents are ever sent. Apple Intelligence, Ollama, and LM Studio run on this Mac and send nothing off it; every other provider receives the above over HTTPS.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var providerFields: some View {
        let kind = model.aiProviderKind
        if kind == .apple {
            Text("Runs on this Mac with Apple Intelligence. Nothing leaves your Mac.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            if kind.requiresAPIKey || kind == .custom {
                SecureField(kind == .custom ? "API Key (optional)" : "API Key", text: $keyDraft)
                    .onSubmit { saveKey() }
                    .help("Stored in your Keychain, one key per provider")
                    .accessibilityLabel("API key for \(kind.title)")
                HStack(spacing: Space.sm) {
                    Button("Save Key") { saveKey() }
                        .help("Save the key in your Keychain")
                    if AIKeychain.key(for: kind) != nil {
                        Label("Saved in Keychain", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(kind.keyPlaceholder)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if kind == .custom {
                TextField("Base URL", text: Binding(
                    get: { model.aiCustomBaseURL },
                    set: { model.aiCustomBaseURL = $0 }))
                    .help("OpenAI-compatible base URL, e.g. https://example.com/v1")
                    .accessibilityLabel("Custom provider base URL")
            }
            TextField("Model", text: modelBinding(for: kind))
                .help(kind.isLocal ? "The model loaded in your local server" : "Model identifier")
                .accessibilityLabel("Model")
            if !kind.defaultModel.isEmpty {
                Text("Default: \(kind.defaultModel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: Space.sm) {
                Button("Test Connection") { testConnection() }
                    .disabled(isTesting)
                    .help("Ask the provider for a one-word reply")
                    .accessibilityLabel("Test connection")
                if isTesting {
                    ProgressView().controlSize(.small)
                }
            }
            if let testResult {
                Label(testResult,
                      systemImage: testResult.hasPrefix("Connected") ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func modelBinding(for kind: AIProviderKind) -> Binding<String> {
        Binding(
            get: { model.aiModel(for: kind) },
            set: { model.setAIModel($0, for: kind) })
    }

    private func saveKey() {
        AIKeychain.setKey(keyDraft, for: model.aiProviderKind)
    }

    private func testConnection() {
        isTesting = true
        testResult = nil
        Task {
            let result = await model.aiTestConnection()
            testResult = result
            isTesting = false
        }
    }
}
