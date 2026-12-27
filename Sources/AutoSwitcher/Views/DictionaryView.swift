//
//  DictionaryView.swift
//  AutoSwitcher
//
//  Phase 7: user-managed whitelist. Words listed here are never auto-
//  corrected, regardless of how the heuristic feels about them.
//

import SwiftUI
import UniformTypeIdentifiers

struct DictionaryView: View {
    @State private var words: [String] = []
    @FocusState private var enteringWord: Bool
    @State private var newWord: String = ""
    @State private var selection: Set<String> = []
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(l10n.t("dict.title"))
                .font(.headline)
            Text(l10n.t("dict.subtitle"))
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                TextField(l10n.t("dict.placeholder"), text: $newWord)
                    .textFieldStyle(.roundedBorder)
                    .focused($enteringWord)
                    .onChange(of:enteringWord) { value in Profiles.shared.editingDictionary = value }
                    .onSubmit(addWord)
                Button(l10n.t("dict.add"), action: addWord)
                    .disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            List(selection: $selection) {
                ForEach(words, id: \.self) { word in
                    Text(word)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))

            HStack {
                Button(l10n.isRussian ? "Импорт…" : "Import…") { transfer(false) }
                Button(l10n.isRussian ? "Экспорт…" : "Export…") { transfer(true) }
                Spacer()
                Button(l10n.t("dict.remove"), action: removeSelected)
                    .disabled(selection.isEmpty)
            }
        }
        .padding(16)
        .onAppear(perform: load)
        .onDisappear { Profiles.shared.editingDictionary = false }
        .onReceive(NotificationCenter.default.publisher(for:UserDefaults.didChangeNotification)) { _ in
            if words != Whitelist.words { load() }
        }
    }

    // MARK: - Persistence (UserDefaults string-array)

    private func load() {
        words = UserDefaults.standard.stringArray(forKey: AppSettings.Keys.whitelistWords) ?? []
    }


    private func transfer(_ exporting:Bool) {
        do {
            if exporting {
                let panel=NSSavePanel()
                panel.nameFieldStringValue="AutoSwitcher.txt"
                guard panel.runModal() == .OK, let url=panel.url else { return }
                try Whitelist.words.joined(separator:"\n").write(to:url,atomically:true,encoding:.utf8)
            } else {
                let panel=NSOpenPanel()
                panel.allowedContentTypes=[.plainText]
                guard panel.runModal() == .OK, let url=panel.url else { return }
                let list=try String(contentsOf:url,encoding:.utf8).components(separatedBy:.newlines)
                Whitelist.merge(list)
                load()
            }
        } catch { NSAlert(error:error).runModal() }
    }
    private func addWord() { Whitelist.merge([newWord]); newWord=""; load() }
    private func removeSelected() { Whitelist.merge([],removing:selection); selection.removeAll(); load() }
}
