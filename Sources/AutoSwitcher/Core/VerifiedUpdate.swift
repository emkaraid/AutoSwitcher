import AppKit
import Security
import Darwin

enum VerifiedUpdate {
    enum Failure: Error { case invalid }
    private static var installing = false
    static private(set) var handoff = false
    static var engineChanged: (() -> Void)?
    private static var panel: NSPanel?
    private static var progressTimer: Timer?

    private static func showProgress(_ task: URLSessionDownloadTask) {
        let w = NSPanel(contentRect:NSRect(x:0,y:0,width:380,height:88),styleMask:[.titled],
                        backing:.buffered,defer:true)
        let ru = L10n.shared.isRussian
        w.title = ru ? "Загрузка обновления" : "Downloading update"
        let bar = NSProgressIndicator(frame:NSRect(x:20,y:30,width:340,height:20))
        bar.style = .bar
        bar.minValue = 0
        bar.maxValue = 1
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        w.contentView?.addSubview(bar)
        w.center()
        w.orderFrontRegardless()
        panel = w
        progressTimer = Timer.scheduledTimer(withTimeInterval:0.15,repeats:true) { _ in
            if task.state == .completed {
                w.title = ru ? "Проверка и запуск" : "Verifying and starting"
                bar.isIndeterminate = true
                bar.startAnimation(nil)
            } else if task.countOfBytesExpectedToReceive > 0 {
                bar.isIndeterminate = false
                bar.doubleValue = task.progress.fractionCompleted
            }
        }
    }

    // A one-use token links the ready signal to the exact child launched
    // by this update. No external path is accepted from launch arguments.
    private static func marker(_ token: UUID) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("AutoSwitcher-" + token.uuidString + ".ready")
    }
    static func confirmStartup(ready:Bool) {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of:"--update-token"), args.indices.contains(i+1),
              let token = UUID(uuidString:args[i+1]) else { return }
        let message = ready ? "\(getpid())|\(UpdateChecker.currentVersion)" : "failed"
        try? Data(message.utf8).write(to:marker(token), options:[.atomic])
    }

    static func backup(_ app:URL, directory:URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let tmp = directory.appendingPathComponent(UUID().uuidString+".zip")
        defer { try? fm.removeItem(at:tmp) }
        try run("/usr/bin/ditto",["-c","-k","--keepParent",app.path,tmp.path])
        try run("/usr/bin/unzip",["-tq",tmp.path])
        guard rename(tmp.path,directory.appendingPathComponent("Previous.zip").path) == 0 else { throw Failure.invalid }
    }

    // Called on the download queue, never on the main run loop.
    private static func launch(_ app:URL,version:String) throws {
        let token = UUID()
        let url = marker(token)
        defer { try? FileManager.default.removeItem(at:url) }
        let child = Process()
        child.executableURL = app.appendingPathComponent("Contents/MacOS/AutoSwitcher")
        child.arguments = ["--update-token",token.uuidString]
        try child.run()
        let expected = "\(child.processIdentifier)|\(version)"
        for _ in 0..<150 {
            guard child.isRunning else { throw Failure.invalid }
            if let result = try? String(contentsOf:url,encoding:.utf8) {
                if result == expected {
                    Thread.sleep(forTimeInterval:0.5)
                    if child.isRunning { return }
                }
                break
            }
            Thread.sleep(forTimeInterval:0.1)
        }
        if child.isRunning { child.terminate() }
        for _ in 0..<20 where child.isRunning { Thread.sleep(forTimeInterval:0.05) }
        if child.isRunning { kill(child.processIdentifier,SIGKILL) }
        child.waitUntilExit()
        throw Failure.invalid
    }

    // Swap back on startup failure. Keep the staging area if rollback fails.
    static func swap(_ installed:URL, _ candidate:URL, preserve:inout Bool,
                     launch:() throws -> Void) throws {
        guard renamex_np(installed.path,candidate.path,UInt32(RENAME_SWAP)) == 0 else { throw Failure.invalid }
        preserve = true
        do {
            try launch()
            preserve = false
        } catch {
            if renamex_np(installed.path,candidate.path,UInt32(RENAME_SWAP)) == 0 { preserve = false }
            throw error
        }
    }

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
        let task = URLSession.shared.downloadTask(with:link) { url,response,error in
            var completed = false
            defer {
                let success = completed
                DispatchQueue.main.async {
                    progressTimer?.invalidate()
                    progressTimer = nil
                    panel?.orderOut(nil)
                    panel = nil
                    installing = false
                    if success { NSApp.terminate(nil) }
                    else if handoff { handoff = false; engineChanged?() }
                }
            }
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
                let support = try fm.url(for:.applicationSupportDirectory,in:.userDomainMask,
                                         appropriateFor:nil,create:true)
                try backup(app,directory:support.appendingPathComponent("AutoSwitcher"))
                DispatchQueue.main.sync {
                    handoff = true
                    engineChanged?()
                }
                try swap(app,new,preserve:&preserve) { try launch(app,version:version) }
                completed = true
            } catch {
                DispatchQueue.main.async {
                    if handoff { handoff=false; engineChanged?() }
                    panel?.orderOut(nil)
                    let alert=NSAlert()
                    alert.messageText=L10n.shared.isRussian ? "Не удалось проверить или установить обновление" : "Could not verify or install the update"
                    alert.informativeText=L10n.shared.isRussian ? "Проверьте доступ к «Программам», подпись и запуск. Копия перед заменой хранится в ~/Library/Application Support/AutoSwitcher/Previous.zip." : "Check Applications folder permissions and release signature."
                    alert.runModal()
                }
            }
        }
        showProgress(task)
        task.resume()
    }
}
