import AppKit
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
            }
        }
        .formStyle(.grouped)
        .fitsContent()
        .frame(width: 520)
    }
}

/// The Settings tabs. Snapshot mode walks through every case.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general, appearance, folders

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .folders: "Folders"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .folders: "folder"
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
