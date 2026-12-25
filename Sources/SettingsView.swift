import AppKit
import SwiftUI

struct AppVisibilitySection: View {
    @ObservedObject var model: Model
    let chooseExcluded: () -> Void
    @State private var query = ""
    @State private var category = 0

    var body: some View {
        let excludedSet = Set(model.excluded.map(AppScanner.canonicalPath))
        let available = Set(model.allApps.map(\.id))
        let duplicateNames = Set(
            Dictionary(grouping: model.allApps, by: { $0.name.lowercased() })
                .filter { $0.value.count > 1 }
                .keys
        )
        let orphaned = model.excluded.filter { !available.contains(AppScanner.canonicalPath($0)) }
        let staleCount = model.staleExcludedPaths.count
        let filtered = model.allApps.filter { app in
            (query.isEmpty || app.name.localizedStandardContains(query))
                && (category == 0
                    || (category == 1 && app.backgroundOnly)
                    || (category == 2 && app.installerName))
        }

        Section("Search apps") {
            TextField("Find apps", text: $query)
                .textFieldStyle(.roundedBorder)
            Picker("Preview", selection: $category) {
                Text("All").tag(0)
                Text("Background only").tag(1)
                Text("Installer names").tag(2)
            }
            .pickerStyle(.segmented)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if model.isScanning && model.allApps.isEmpty {
                        Text("Searching…").foregroundStyle(.secondary)
                    } else if filtered.isEmpty {
                        Text("No apps found").foregroundStyle(.secondary)
                    }
                    ForEach(filtered) { app in
                        Toggle(isOn: Binding(
                            get: { !excludedSet.contains(app.id) },
                            set: { model.setAppVisible(path: app.id, visible: $0) }
                        )) {
                            HStack(spacing: 8) {
                                Image(nsImage: app.icon)
                                    .renderingMode(.original)
                                    .resizable()
                                    .frame(width: 20, height: 20)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        Text(app.name).lineLimit(1)
                                        if let badge = app.sourceBadge {
                                            Text(verbatim: badge)
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                                        }
                                    }
                                    if duplicateNames.contains(app.name.lowercased()) {
                                        Text(URL(fileURLWithPath: app.id).deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }
                                Spacer(minLength: 8)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(Text(app.name))
                        .help(app.id)
                    }
                }
                .padding(.vertical, 3)
            }
            .frame(height: 160)

            HStack {
                Button("Exclude another app…", action: chooseExcluded)
                Spacer()
                if staleCount > 0 {
                    Button(String(format: NSLocalizedString("Remove %d missing", comment: ""), staleCount)) {
                        model.removeStaleExclusions()
                    }
                    .controlSize(.small)
                }
            }

            if !model.isScanning && !orphaned.isEmpty {
                Text("Excluded outside search folders")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(orphaned, id: \.self) { path in
                    HStack {
                        Text(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
                            .help(path)
                        Spacer()
                        Button("Restore") { model.setAppVisible(path: path, visible: true) }
                    }
                }
            }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: Model
    @State private var aliasPath = ""
    @State private var aliasText = ""
    @State private var confirmResetLearning = false
    @State private var page: Page? = .general

    private enum Page: Hashable {
        case general, apps, aliases, requests, configuration
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            model.addFolder(url.path)
        }
    }

    private func chooseExcluded() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.applicationBundle]
        if panel.runModal() == .OK, let url = panel.url {
            model.setAppVisible(path: url.path, visible: false)
        }
    }

    private func chooseAliasApp() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.applicationBundle]
        if panel.runModal() == .OK, let url = panel.url {
            aliasPath = AppScanner.canonicalPath(url.path)
        }
    }

    private func chooseScripts() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            model.scripts = url.path
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let config = try ConfigStore.decode(Data(contentsOf: url))
                try ConfigStore.replace(config)
                model.loadSettings()
            } catch {
                model.error = error.localizedDescription
            }
        }
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Keylight.json"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try ConfigStore.encode(ConfigStore.read()).write(to: url, options: .atomic)
            } catch {
                model.error = error.localizedDescription
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                Label("General", systemImage: "gearshape").tag(Page.general)
                Label("Search apps", systemImage: "app.badge.checkmark").tag(Page.apps)
                Label("App aliases", systemImage: "text.badge.plus").tag(Page.aliases)
                Label("Requests", systemImage: "tray").tag(Page.requests)
                Label("Configuration", systemImage: "folder").tag(Page.configuration)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 160, ideal: 185, max: 230)
        } detail: {
            Form {
                switch page ?? .general {
                case .general:
                    generalSection
                case .apps:
                    appsSection
                case .aliases:
                    aliasesSection
                case .requests:
                    RequestSettingsView(model: model.requests)
                case .configuration:
                    configurationSection
                }
            }
            .formStyle(.grouped)
        }
        .frame(minWidth: 650, minHeight: 480)
    }

    @ViewBuilder private var generalSection: some View {
        Section("General") {
            HStack {
                Text("Shortcut")
                Spacer()
                Picker("", selection: $model.modifier) {
                    ForEach(["⌘", "⌥", "⌃", "⌘ ⇧", "⌘ ⌥", "⌃ ⌥", "⌘ ⌥ ⇧"], id: \.self) { Text($0) }
                }
                .labelsHidden()
                .frame(width: 100)
                Picker("", selection: $model.key) {
                    ForEach(["Space"] + Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init), id: \.self) { Text($0) }
                }
                .labelsHidden()
                .frame(width: 110)
            }
            Picker("Search theme", selection: $model.theme) {
                ForEach(["Liquid Glass", "Cyberpunk 2077", "Windows XP", "Nothing"], id: \.self) { Text($0) }
            }
            Picker("App icons", selection: $model.iconStyle) {
                Text("Original (when available)").tag("Original")
                Text("System").tag("System")
            }
            Toggle("Record clipboard history", isOn: $model.clipboardHistoryEnabled)
                .accessibilityIdentifier("settings.clipboardHistory")
            Text("Text and images are stored locally without encryption. Unmarked passwords may be saved.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if model.modifier == "⌘" && model.key == "Space" {
                Text("Spotlight may use this shortcut.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            if let error = model.error {
                Text(error).foregroundStyle(.red).font(.caption)
            }
        }
        Section("Keylight") {
            HStack {
                Button("Refresh Apps") { model.refresh() }
                Button("Quit Keylight") { NSApp.terminate(nil) }
            }
        }
    }

    @ViewBuilder private var appsSection: some View {
        Section("App folders") {
            ForEach(model.folders, id: \.self) { path in
                let isCommon = AppScanner.isCommonFolder(path)
                HStack {
                    Image(systemName: isCommon ? "folder" : "folder.badge.gearshape")
                    Text(path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if !isCommon {
                        Text("Custom")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                    }
                    Spacer()
                    Button {
                        model.removeFolder(path)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Remove"))
                }
            }
            Button("Add folder…", action: chooseFolder)
            if !model.unavailableFolders.isEmpty {
                Text("Some folders could not be read.")
                    .foregroundStyle(.orange)
                    .font(.caption)
            }
        }

        if !model.discoveredExtraFolders.isEmpty {
            Section("Discovered app folders") {
                ForEach(model.discoveredExtraFolders) { folder in
                    HStack {
                        Image(systemName: "folder.badge.plus")
                        VStack(alignment: .leading, spacing: 1) {
                            Text(folder.label).font(.body)
                            Text(folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button("Add") { model.addFolder(folder.path) }
                    }
                }
            }
        }

        AppVisibilitySection(model: model, chooseExcluded: chooseExcluded)
    }

    @ViewBuilder private var aliasesSection: some View {
        Section("Search learning") {
            Text("Keylight learns from apps opened for each search. Learning stays on this Mac.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let error = model.learningError {
                Text(error).foregroundStyle(.red).font(.caption)
            }
            Button("Reset Search Learning…") { confirmResetLearning = true }
                .accessibilityIdentifier("settings.resetSearchLearning")
                .confirmationDialog("Reset Search Learning?", isPresented: $confirmResetLearning) {
                    Button("Reset", role: .destructive) { model.resetSearchLearning() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Learned rankings will be removed. Aliases and other settings will stay unchanged.")
                }
        }
        Section("App aliases") {
            ForEach(model.aliases.keys.sorted(), id: \.self) { path in
                ForEach(model.aliases[path] ?? [], id: \.self) { alias in
                    HStack {
                        Text(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
                        Text("→").foregroundStyle(.secondary)
                        Text(alias)
                        Spacer()
                        Button {
                            model.changeAlias(path: path, alias: alias, add: false)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Remove alias"))
                    }
                }
            }
            HStack {
                Button(action: chooseAliasApp) {
                    if aliasPath.isEmpty {
                        Text("Choose App…")
                    } else {
                        Text(URL(fileURLWithPath: aliasPath).deletingPathExtension().lastPathComponent)
                    }
                }
                TextField("Alias", text: $aliasText)
                Button("Add") {
                    model.changeAlias(path: aliasPath, alias: aliasText, add: true)
                    aliasText = ""
                }
                .disabled(aliasPath.isEmpty || aliasText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    @ViewBuilder private var configurationSection: some View {
        Section("Configuration") {
            HStack {
                Button("Import…", action: importSettings)
                Button("Export…", action: exportSettings)
            }
        }
        Section("Commands") {
            HStack {
                if model.scripts.isEmpty {
                    Text("No folder selected")
                } else {
                    Text(model.scripts.replacingOccurrences(of: NSHomeDirectory(), with: "~")).lineLimit(1)
                }
                Spacer()
                Button("Choose…", action: chooseScripts)
            }
        }
    }
}
