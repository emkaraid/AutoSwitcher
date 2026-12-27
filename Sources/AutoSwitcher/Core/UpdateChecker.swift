import AppKit
import Foundation

enum UpdateChecker {

    static let apiURL = URL(string: "https://api.github.com/repos/emkaraid/AutoSwitcher/releases/latest")!
    static let releasesPage = URL(string: "https://github.com/emkaraid/AutoSwitcher/releases/latest")!

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Kick off the check; all UI happens back on the main thread.
    static func checkNow() {
        var request = URLRequest(url: apiURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15

        URLSession.shared.dataTask(with: request) { data, response, error in
            var outcome: Outcome = .error
            if error == nil, (response as? HTTPURLResponse)?.statusCode == 200,
               let data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let tag = json["tag_name"] as? String {
                let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                outcome = isNewer(latest, than: currentVersion)
                    ? .updateAvailable(latest, download: dmgURL(in: json), notes:summary(json["body"] as? String))
                    : .upToDate
            }
            DispatchQueue.main.async { present(outcome) }
        }.resume()
    }

    /// The release's DMG asset, if it has one. Falls back to nil — the
    /// caller then opens the release page instead.
    static func dmgURL(in release: [String: Any]) -> URL? {
        let assets = release["assets"] as? [[String: Any]] ?? []
        for asset in assets {
            if let name = asset["name"] as? String,
               name.lowercased().hasSuffix(".dmg"),
               let link = asset["browser_download_url"] as? String,
               let url = URL(string: link),
               url.scheme == "https", url.host == "github.com",
               let tag = release["tag_name"] as? String,
               tag.range(of: #"^v[0-9]+\.[0-9]+\.[0-9]+$"#,options:.regularExpression) != nil,
               name == "AutoSwitcher-" + tag.dropFirst() + ".dmg",
               link == "https://github.com/emkaraid/AutoSwitcher/releases/download/"+tag+"/"+name {
                return url
            }
        }
        return nil
    }

    /// Numeric dotted-version compare: returns true when `candidate` is
    /// strictly newer than `current` ("1.10.0" > "1.9.1").
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    static func summary(_ notes:String?) -> String {
        guard let notes else { return "" }
        let lines = notes.components(separatedBy:.newlines)
            .map { $0.trimmingCharacters(in:.whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.contains("SHA-256") }
            .prefix(6).joined(separator:"\n")
        return String(lines.prefix(600))
    }

    // MARK: - UI

    private enum Outcome {
        case updateAvailable(String, download: URL?, notes:String)
        case upToDate
        case error
    }

    private static func present(_ outcome: Outcome) {
        let l10n = L10n.shared
        let alert = NSAlert()
        alert.alertStyle = .informational

        switch outcome {
        case .updateAvailable(let version, let download, let notes):
            Diag.log("update check: \(version) available (current \(currentVersion))")
            alert.messageText = l10n.t("upd.available", version)
            if download != nil {
                alert.informativeText = l10n.isRussian ? "Установлена версия \(currentVersion). После проверки подписи приложение перезапустится." : "Installed version \(currentVersion). AutoSwitcher will restart after verifying the signature."
                alert.addButton(withTitle:l10n.isRussian ? "Установить" : "Install")
            }
            if !notes.isEmpty {
                alert.informativeText += "\n\n" + (l10n.isRussian ? "Что изменилось" : "Release notes") + "\n" + notes
            }
            alert.addButton(withTitle: l10n.t("upd.download"))
            alert.addButton(withTitle: l10n.t("upd.later"))
            NSApp.activate(ignoringOtherApps: true)
            let choice = alert.runModal()
            if choice == .alertFirstButtonReturn, let download {
                VerifiedUpdate.install(download,version:version)
            } else if choice == (download == nil ? .alertFirstButtonReturn : .alertSecondButtonReturn) {
                // Direct DMG link when the release has one; the page otherwise.
                NSWorkspace.shared.open(download ?? releasesPage)
            }
        case .upToDate:
            Diag.log("update check: up to date (\(currentVersion))")
            alert.messageText = l10n.t("upd.latest")
            alert.informativeText = l10n.t("upd.latestInfo", currentVersion)
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        case .error:
            Diag.log("update check failed")
            alert.alertStyle = .warning
            alert.messageText = l10n.t("upd.error")
            alert.informativeText = l10n.t("upd.errorInfo")
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
}
