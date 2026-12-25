//
//  AppExceptionsView.swift
//  AutoSwitcher
//
//  Settings tab for the app ignore list (terminals, IDEs, password
//  managers…). The engine already reloads the list live through the
//  UserDefaults observer in AppIgnoreList, so this view only needs to
//  read/write the `ignoredBundleIDs` array.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct AppExceptionsView: View {
    @ObservedObject private var l10n = L10n.shared

    @ObservedObject private var profiles = Profiles.shared
    @State private var bundleIDs: [String] = AppExceptionsView.load()
    private var ids:[String] {
        Array(Set(bundleIDs + Array(profiles.modes.keys) + Array(profiles.layouts.keys))).sorted()
    }
    private func mode(_ id:String) -> Binding<String> {
        Binding(get:{bundleIDs.contains(id) ? "disabled" : profiles.modes[id] ?? "inherit"},set:{ value in
            bundleIDs.removeAll { $0 == id }
            if value == "disabled" { bundleIDs.append(id) }
            profiles.modes[id] = value
            persist()
        })
    }
    @State private var selection = Set<String>()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(l10n.t("apps.title"))
                .font(.headline)
            Text(l10n.isRussian ? "Настройте режим и язык при переходе в приложение." : "Choose mode and layout when switching apps.")
                .font(.caption)
                .foregroundStyle(.secondary)

            List(selection: $selection) {
                ForEach(ids, id: \.self) { id in
                    HStack {
                        AppRow(bundleID:id)
                        Spacer()
                        Picker("",selection:mode(id)) {
                            Text(l10n.isRussian ? "Общий" : "Default").tag("inherit")
                            ForEach(TypingMode.allCases,id:\.self) { Text($0.label).tag($0.rawValue) }
                        }.labelsHidden().frame(width:145)
                        Picker("",selection:Binding(get:{profiles.layouts[id] ?? ""},set:{profiles.layouts[id]=$0})) {
                            Text(l10n.isRussian ? "Как есть" : "Keep").tag("")
                            Text(l10n.isRussian ? "Запоминать" : "Remember").tag("remember")
                            Text("Русский").tag("ru")
                            Text("English").tag("en")
                        }.labelsHidden().frame(width:135).disabled(bundleIDs.contains(id))
                    }.tag(id)
                }
            }
            .listStyle(.bordered)

            HStack {
                Button(l10n.t("apps.add")) { addViaOpenPanel() }
                Button(l10n.t("apps.remove")) {
                    for id in selection { profiles.layouts[id]=nil; profiles.modes[id]=nil }
                    bundleIDs.removeAll { selection.contains($0) }
                    selection.removeAll()
                    persist()
                }
                .disabled(selection.isEmpty)
                Spacer()
                Button(l10n.t("apps.reset")) {
                    profiles.modes=[:]; profiles.layouts=[:]
                    bundleIDs = AppSettings.defaultIgnoredBundleIDs
                    selection.removeAll()
                    persist()
                }
            }
        }
        .padding(16)
        .onAppear { bundleIDs = AppExceptionsView.load() }
    }

    private static func load() -> [String] {
        UserDefaults.standard.stringArray(forKey: AppSettings.Keys.ignoredBundleIDs)
            ?? AppSettings.defaultIgnoredBundleIDs
    }

    private func persist() {
        UserDefaults.standard.set(bundleIDs, forKey: AppSettings.Keys.ignoredBundleIDs)
    }

    private func addViaOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier else { continue }
            if !ids.contains(id) {
                profiles.modes[id]="inherit"
            }
        }
        bundleIDs.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        persist()
    }
}

/// One row: app icon + display name when the app is installed, otherwise
/// just the raw bundle identifier.
private struct AppRow: View {
    let bundleID: String

    var body: some View {
        HStack(spacing: 8) {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 0) {
                    Text(FileManager.default.displayName(atPath: url.path))
                    Text(bundleID)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                Image(systemName: "app.dashed")
                    .frame(width: 20, height: 20)
                Text(bundleID)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 1)
    }
}
