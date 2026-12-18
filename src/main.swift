import AppKit
import ServiceManagement

if CommandLine.arguments.contains("--check-update") {
    DispatchQueue.global().async {
        let checker = UpdateChecker()
        let semaphore = DispatchSemaphore(value: 0)
        checker.check(manual: true) { message, _ in
            print(message)
            fflush(stdout)
            semaphore.signal()
        }
        semaphore.wait()
        exit(EXIT_SUCCESS)
    }
    dispatchMain()
}

private let mailBundleID = "com.apple.mail"
private let showInMenuBarKey = "showInMenuBar"
private let priorityColoringKey = "priorityColoringEnabled"
private let highColorKey = "priorityHighColor"
private let lowColorKey = "priorityLowColor"
private let launchAtLoginKey = "launchAtLogin"

private let mailColorChoices: [(id: String, title: String)] = [
    ("red", "Červená"),
    ("orange", "Oranžová"),
    ("yellow", "Žlutá"),
    ("green", "Zelená"),
    ("blue", "Modrá"),
    ("purple", "Fialová"),
    ("gray", "Šedá")
]

private func storedMailColor(forKey key: String, default id: String) -> String {
    let value = UserDefaults.standard.string(forKey: key) ?? id
    return mailColorChoices.contains(where: { $0.id == value }) ? value : id
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var settingsCheckbox: NSButton?
    private var priorityCheckbox: NSButton?
    private var highColorPopup: NSPopUpButton?
    private var lowColorPopup: NSPopUpButton?
    private var loginCheckbox: NSButton?
    private let queue = DispatchQueue(label: "cz.samekt.mail-barvy-radku.sync")
    private let stateLock = NSLock()
    private var workerRunning = false
    private var lastFull = Date.distantPast
    private var forceFull = true
    private var lastSummary = "Čekám na Mail"
    private var enabled = true

    private lazy var selectionScript = loadScript("selection")
    private lazy var inboxScript = loadScript("inbox")
    private let updates = UpdateChecker()

    private var showInMenuBar: Bool {
        get {
            if UserDefaults.standard.object(forKey: showInMenuBarKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: showInMenuBarKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: showInMenuBarKey) }
    }

    private var mailIsRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: mailBundleID).isEmpty
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        clearPause()
        registerWatcher()
        observeMail()
        applyMenuBarVisibility()

        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.enqueueWork()
        }

        if mailIsRunning {
            enqueueWork()
        } else if launchAtLogin {
            setSummary("Mail neběží")
        } else {
            setSummary("Mail neběží")
            showSettings()
        }

        updates.startAutomaticChecks { [weak self] message in
            self?.setSummary(message)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !showInMenuBar || !mailIsRunning {
            showSettings()
        }
        return false
    }

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()

        let status = NSMenuItem(title: lastSummary, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        let toggleTitle = enabled ? "Pozastavit" : "Spustit"
        menu.addItem(item(toggleTitle, #selector(toggleEnabled)))
        menu.addItem(item("Zkontrolovat schránku teď", #selector(checkNow)))
        menu.addItem(item("Nastavení…", #selector(openSettings)))

        let menuBarItem = item("Zobrazovat v horní liště", #selector(toggleMenuBar(_:)))
        menuBarItem.state = showInMenuBar ? .on : .off
        menu.addItem(menuBarItem)
        menu.addItem(.separator())

        let version = NSMenuItem(title: "Verze \(UpdateChecker.currentVersionText)", action: nil, keyEquivalent: "")
        version.isEnabled = false
        menu.addItem(version)
        let updatesItem = item("Automatické aktualizace", #selector(toggleUpdates(_:)))
        updatesItem.state = UpdateChecker.updatesEnabled ? .on : .off
        menu.addItem(updatesItem)
        menu.addItem(item("Zkontrolovat aktualizace", #selector(checkForUpdates)))
        menu.addItem(.separator())
        menu.addItem(item("Ukončit", #selector(quit)))
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === settingsWindow else { return }
        if mailIsRunning || launchAtLogin {
            NSApp.setActivationPolicy(.accessory)
        } else {
            NSApp.terminate(nil)
        }
    }

    @objc private func toggleEnabled() {
        enabled.toggle()
        updateIcon()
        if enabled {
            forceFull = true
            enqueueWork()
        }
    }

    @objc private func checkNow() {
        stateLock.lock()
        forceFull = true
        stateLock.unlock()
        enabled = true
        updateIcon()
        enqueueWork()
    }

    @objc private func toggleUpdates(_ sender: NSMenuItem) {
        UpdateChecker.updatesEnabled = sender.state != .on
    }

    @objc private func checkForUpdates() {
        setSummary("Kontroluji aktualizace…")
        updates.check(manual: true) { [weak self] message, _ in
            self?.setSummary(message)
        }
    }

    @objc private func toggleMenuBar(_ sender: NSMenuItem) {
        showInMenuBar = sender.state != .on
        applyMenuBarVisibility()
        if !showInMenuBar {
            showSettings()
        }
    }

    @objc private func openSettings() {
        showSettings()
    }

    @objc private func settingsCheckboxChanged(_ sender: NSButton) {
        showInMenuBar = sender.state == .on
        applyMenuBarVisibility()
    }

    @objc private func priorityCheckboxChanged(_ sender: NSButton) {
        priorityColoringEnabled = sender.state == .on
        highColorPopup?.isEnabled = priorityColoringEnabled
        lowColorPopup?.isEnabled = priorityColoringEnabled
        scheduleRecolor()
    }

    @objc private func highColorChanged(_ sender: NSPopUpButton) {
        highPriorityColor = sender.selectedItem?.representedObject as? String ?? "red"
        scheduleRecolor()
    }

    @objc private func lowColorChanged(_ sender: NSPopUpButton) {
        lowPriorityColor = sender.selectedItem?.representedObject as? String ?? "gray"
        scheduleRecolor()
    }

    @objc private func loginCheckboxChanged(_ sender: NSButton) {
        launchAtLogin = sender.state == .on
        applyLoginItem()
    }

    private func scheduleRecolor() {
        stateLock.lock()
        forceFull = true
        stateLock.unlock()
        enqueueWork()
    }

    @objc private func quit() {
        pauseUntilMailRestarts()
        NSApp.terminate(nil)
    }

    @objc private func mailLaunched(_ notification: Notification) {
        guard isMail(notification) else { return }
        stateLock.lock()
        forceFull = true
        stateLock.unlock()
        updateIcon()
        enqueueWork()
    }

    @objc private func mailTerminated(_ notification: Notification) {
        guard isMail(notification) else { return }
        setSummary("Mail neběží")
        updateIcon()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            if self.mailIsRunning {
                self.stateLock.lock()
                self.forceFull = true
                self.stateLock.unlock()
                self.updateIcon()
                self.enqueueWork()
                return
            }
            if self.settingsWindow?.isVisible == true { return }
            NSApp.terminate(nil)
        }
    }

    private func enqueueWork() {
        guard enabled, mailIsRunning else { return }
        stateLock.lock()
        if workerRunning {
            stateLock.unlock()
            return
        }
        workerRunning = true
        let runFull: Bool = {
            if forceFull || Date().timeIntervalSince(lastFull) >= 60 {
                forceFull = false
                lastFull = Date()
                return true
            }
            return false
        }()
        stateLock.unlock()

        queue.async { [weak self] in
            guard let self else { return }
            self.performSync(includeInbox: runFull)
            self.stateLock.lock()
            self.workerRunning = false
            self.stateLock.unlock()
        }
    }

    private func performSync(includeInbox: Bool) {
        guard mailIsRunning else { return }
        let selectionResult = runAppleScript(configuredScript(selectionScript))
        if selectionResult == "off" {
            setSummary("Mail neběží")
            return
        }
        if selectionResult.hasPrefix("error:") {
            setSummary(selectionResult.replacingOccurrences(of: "error:", with: "Chyba: "))
            return
        }

        var summary = "Výběr \(label(from: selectionResult))"
        if includeInbox {
            let inboxResult = runAppleScript(configuredScript(inboxScript))
            if inboxResult == "off" {
                setSummary("Mail neběží")
                return
            }
            if inboxResult.hasPrefix("error:") {
                setSummary(inboxResult.replacingOccurrences(of: "error:", with: "Chyba: "))
                return
            }
            summary = "Schránka \(label(from: inboxResult))"
            log(summary)
        } else if changedCount(from: selectionResult) > 0 {
            log(summary)
        }
        setSummary(summary)
    }

    private func runAppleScript(_ source: String) -> String {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            return "error:skript nelze přeložit"
        }
        let result = script.executeAndReturnError(&error)
        if let error {
            let message = error[NSAppleScript.errorMessage] as? String ?? "neznámá chyba AppleScriptu"
            return "error:\(message)"
        }
        return result.stringValue ?? "changed=0"
    }

    private func configuredScript(_ source: String) -> String {
        let enabled = priorityColoringEnabled ? "true" : "false"
        return source
            .replacingOccurrences(of: "property priorityEnabled : true", with: "property priorityEnabled : \(enabled)")
            .replacingOccurrences(of: "property highColorName : \"red\"", with: "property highColorName : \"\(highPriorityColor)\"")
            .replacingOccurrences(of: "property lowColorName : \"gray\"", with: "property lowColorName : \"\(lowPriorityColor)\"")
    }

    private var priorityColoringEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: priorityColoringKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: priorityColoringKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: priorityColoringKey) }
    }

    private var highPriorityColor: String {
        get { storedMailColor(forKey: highColorKey, default: "red") }
        set { UserDefaults.standard.set(newValue, forKey: highColorKey) }
    }

    private var lowPriorityColor: String {
        get { storedMailColor(forKey: lowColorKey, default: "gray") }
        set { UserDefaults.standard.set(newValue, forKey: lowColorKey) }
    }

    private var launchAtLogin: Bool {
        get { UserDefaults.standard.bool(forKey: launchAtLoginKey) }
        set { UserDefaults.standard.set(newValue, forKey: launchAtLoginKey) }
    }

    private func loadScript(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "applescript"),
              let source = try? String(contentsOf: url, encoding: .utf8) else {
            return "return \"error:chybí \(name).applescript\""
        }
        return source
    }

    private func label(from result: String) -> String {
        let count = changedCount(from: result)
        if count == 0 { return "beze změny" }
        if count == 1 { return "1 zpráva" }
        if count < 5 { return "\(count) zprávy" }
        return "\(count) zpráv"
    }

    private func changedCount(from result: String) -> Int {
        guard let value = result.split(separator: "=").last else { return 0 }
        return Int(value) ?? 0
    }

    private func setSummary(_ text: String) {
        DispatchQueue.main.async {
            self.lastSummary = text
        }
    }

    private func updateIcon() {
        let symbol = enabled && mailIsRunning ? "flag.fill" : "flag.slash"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Barvy řádků v Mailu")
        image?.isTemplate = true
        statusItem?.button?.image = image
    }

    private func applyMenuBarVisibility() {
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            item.isVisible = false
            statusItem = item
        }
        statusItem?.isVisible = showInMenuBar
        refreshSettingsControls()
        updateIcon()
    }

    private func showSettings() {
        NSApp.setActivationPolicy(.regular)
        if settingsWindow == nil {
            buildSettingsWindow()
        }
        refreshSettingsControls()
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildSettingsWindow() {
        let menuBarBox = NSButton(
            checkboxWithTitle: "Zobrazovat v horní liště",
            target: self,
            action: #selector(settingsCheckboxChanged(_:))
        )
        settingsCheckbox = menuBarBox

        let priorityBox = NSButton(
            checkboxWithTitle: "Barvit podle priority",
            target: self,
            action: #selector(priorityCheckboxChanged(_:))
        )
        priorityCheckbox = priorityBox

        let highPopup = colorPopup(action: #selector(highColorChanged(_:)))
        let lowPopup = colorPopup(action: #selector(lowColorChanged(_:)))
        highColorPopup = highPopup
        lowColorPopup = lowPopup

        let loginBox = NSButton(
            checkboxWithTitle: "Spouštět po přihlášení",
            target: self,
            action: #selector(loginCheckboxChanged(_:))
        )
        loginCheckbox = loginBox

        let text = NSTextField(wrappingLabelWithString: "Vlajka má pořád přednost před prioritou. Aplikace skončí, když zavřeš Mail. Po přihlášení se spustí jen když je tahle volba zapnutá. Schovanou ikonu zapneš tady.")
        text.preferredMaxLayoutWidth = 400

        let stack = NSStackView(views: [
            text,
            menuBarBox,
            priorityBox,
            labeledRow("Vysoká priorita", highPopup),
            labeledRow("Nízká priorita", lowPopup),
            loginBox
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 280),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Nastavení"
        window.isReleasedWhenClosed = false
        window.delegate = self
        let content = NSView()
        window.contentView = content
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            content.widthAnchor.constraint(equalToConstant: 440)
        ])
        window.center()
        settingsWindow = window
    }

    private func colorPopup(action: Selector) -> NSPopUpButton {
        let popup = NSPopUpButton()
        for choice in mailColorChoices {
            popup.addItem(withTitle: choice.title)
            popup.lastItem?.representedObject = choice.id
        }
        popup.target = self
        popup.action = action
        popup.translatesAutoresizingMaskIntoConstraints = false
        popup.widthAnchor.constraint(equalToConstant: 160).isActive = true
        return popup
    }

    private func labeledRow(_ title: String, _ popup: NSPopUpButton) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 140).isActive = true
        let row = NSStackView(views: [label, popup])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        return row
    }

    private func refreshSettingsControls() {
        settingsCheckbox?.state = showInMenuBar ? .on : .off
        priorityCheckbox?.state = priorityColoringEnabled ? .on : .off
        highColorPopup?.isEnabled = priorityColoringEnabled
        lowColorPopup?.isEnabled = priorityColoringEnabled
        selectColor(highColorPopup, highPriorityColor)
        selectColor(lowColorPopup, lowPriorityColor)
        loginCheckbox?.state = launchAtLogin ? .on : .off
    }

    private func selectColor(_ popup: NSPopUpButton?, _ colorID: String) {
        guard let popup else { return }
        for item in popup.itemArray where (item.representedObject as? String) == colorID {
            popup.select(item)
            return
        }
    }

    private func observeMail() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(mailLaunched(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(mailTerminated(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    }

    private func isMail(_ notification: Notification) -> Bool {
        let running = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        return running?.bundleIdentifier == mailBundleID
    }

    private func registerWatcher() {
        applyLoginItem()
        do {
            try installLaunchAgent()
        } catch {
            let message = error.localizedDescription
            setSummary("Spuštění s Mailem: \(message)")
            log("hlídač: \(message)")
        }
    }

    private func installLaunchAgent() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        let agents = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        try fm.createDirectory(at: agents, withIntermediateDirectories: true)

        let appPath = Bundle.main.bundlePath.replacingOccurrences(of: "'", with: "'\\''")
        let scriptURL = supportDirectory.appendingPathComponent("watch.sh")
        let script = """
        #!/bin/sh
        paused="$HOME/Library/Application Support/cz.samekt.mail-barvy-radku/paused"
        mailpid=$(/usr/bin/pgrep -x Mail | /usr/bin/head -1)
        [ -n "$mailpid" ] || exit 0
        if [ -f "$paused" ] && [ "$(/bin/cat "$paused")" = "$mailpid" ]; then
          exit 0
        fi
        if /usr/bin/pgrep -xq MailBarvyRadku; then
          exit 0
        fi
        /usr/bin/open -g '\(appPath)'
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let label = "cz.samekt.mail-barvy-radku.watch"
        let plist: [String: Any] = [
            "Label": label,
            "RunAtLoad": true,
            "StartInterval": 10,
            "LimitLoadToSessionType": "Aqua",
            "ProgramArguments": ["/bin/sh", scriptURL.path]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        let plistURL = agents.appendingPathComponent("\(label).plist")
        try data.write(to: plistURL)

        let domain = "gui/\(getuid())"
        launchctl(["bootout", "\(domain)/\(label)"])
        let status = launchctl(["bootstrap", domain, plistURL.path])
        if status != 0 {
            throw NSError(domain: "cz.samekt.mail-barvy-radku", code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: "hlídač se nenačetl (\(status))"
            ])
        }
        launchctl(["enable", "\(domain)/\(label)"])
    }

    @discardableResult
    private func launchctl(_ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return -1
        }
        process.waitUntilExit()
        return process.terminationStatus
    }

    private var supportDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/cz.samekt.mail-barvy-radku", isDirectory: true)
    }

    private var pausedURL: URL {
        supportDirectory.appendingPathComponent("paused")
    }

    private func applyLoginItem() {
        let service = SMAppService.mainApp
        do {
            if launchAtLogin {
                if service.status != .enabled {
                    try service.register()
                }
            } else if service.status == .enabled {
                try service.unregister()
            }
        } catch {
            setSummary("Přihlášení: \(error.localizedDescription)")
        }
    }

    private func clearPause() {
        try? FileManager.default.removeItem(at: pausedURL)
    }

    private func pauseUntilMailRestarts() {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: mailBundleID).first?.processIdentifier else {
            return
        }
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try? "\(pid)".write(to: pausedURL, atomically: true, encoding: .utf8)
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func log(_ text: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/mail-barvy-radku.log")
        let line = "\(Date()) \(text)\n"
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: url.path),
               let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url)
            }
        }
    }
}
