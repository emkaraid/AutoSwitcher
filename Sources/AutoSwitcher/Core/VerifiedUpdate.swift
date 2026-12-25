import AppKit
import Security
import Darwin

enum VerifiedUpdate {
    enum Failure: Error { case invalid }
    private static var installing = false
    static let id = "com.autoswitcher.app"

    static func validate(_ url: URL, version: String, installed: URL = Bundle.main.bundleURL,
                         currentVersion: String = UpdateChecker.currentVersion) throws {
        let flags = SecCSFlags(rawValue:0)
        var current: SecStaticCode?
        var next: SecStaticCode?
        var requirement: SecRequirement?
        guard let bundle = Bundle(url:url), bundle.bundleIdentifier == id,
              bundle.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String == version,
              UpdateChecker.isNewer(version,than:currentVersion),
              SecStaticCodeCreateWithPath(installed as CFURL,flags,&current) == errSecSuccess,
              let current, SecCodeCopyDesignatedRequirement(current,flags,&requirement) == errSecSuccess,
              let requirement,
              SecStaticCodeCreateWithPath(url as CFURL,flags,&next) == errSecSuccess, let next,
              SecStaticCodeCheckValidity(next,SecCSFlags(rawValue:kSecCSStrictValidate | kSecCSCheckAllArchitectures),requirement) == errSecSuccess else { throw Failure.invalid }
    }
    private static func run(_ exe:String, _ args:[String]) throws {
        let p=Process()
        p.executableURL=URL(fileURLWithPath:exe)
        p.arguments=args
        p.standardOutput=FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Failure.invalid }
    }
    static func install(_ link:URL, version:String) {
        guard !installing else { return }
        guard Bundle.main.bundlePath == "/Applications/AutoSwitcher.app" else {
            NSWorkspace.shared.open(link)
            return
        }
        installing=true
        URLSession.shared.downloadTask(with:link) { url,response,error in
            defer { DispatchQueue.main.async { installing=false } }
            let fm = FileManager.default
            let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let mount = root.appendingPathComponent("volume")
            let app = Bundle.main.bundleURL
            let stage = app.deletingLastPathComponent().appendingPathComponent(".AutoSwitcher-\(UUID().uuidString)")
            let new = stage.appendingPathComponent("AutoSwitcher.app")
            var mounted=false
            var preserve=false
            defer {
                if mounted { try? run("/usr/bin/hdiutil",["detach",mount.path]) }
                if !mounted || !fm.fileExists(atPath:mount.appendingPathComponent("AutoSwitcher.app").path) {
                    try? fm.removeItem(at:root)
                }
                if !preserve { try? fm.removeItem(at:stage) }
            }
            do {
                guard error == nil, let url, (response as? HTTPURLResponse)?.statusCode == 200,
                      response?.url?.scheme == "https" else { throw Failure.invalid }
                try fm.createDirectory(at:mount,withIntermediateDirectories:true)
                let image=root.appendingPathComponent("update.dmg")
                try fm.moveItem(at:url,to:image)
                try run("/usr/bin/hdiutil",["attach","-readonly","-nobrowse","-noautoopen","-mountpoint",mount.path,image.path])
                mounted=true
                let source=mount.appendingPathComponent("AutoSwitcher.app")
                guard try source.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else { throw Failure.invalid }
                try validate(source,version:version)
                try fm.createDirectory(at:stage,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                try fm.copyItem(at:source,to:new)
                try validate(new,version:version)
                guard renamex_np(app.path,new.path,UInt32(RENAME_SWAP)) == 0 else { throw Failure.invalid }
                preserve=true
                do {
                    try run("/usr/bin/open",["-n",app.path])
                    preserve=false
                    DispatchQueue.main.async { NSApp.terminate(nil) }
                } catch {
                    if renamex_np(app.path,new.path,UInt32(RENAME_SWAP)) == 0 { preserve=false }
                    throw error
                }
            } catch {
                DispatchQueue.main.async {
                    let alert=NSAlert()
                    alert.messageText=L10n.shared.isRussian ? "Не удалось проверить или установить обновление" : "Could not verify or install the update"
                    alert.informativeText=L10n.shared.isRussian ? "Проверьте доступ к папке «Программы» и подпись релиза." : "Check Applications folder permissions and release signature."
                    alert.runModal()
                }
            }
        }.resume()
    }
}
