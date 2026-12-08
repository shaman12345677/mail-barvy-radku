import AppKit

final class UpdateChecker: @unchecked Sendable {
    static let repo = "shaman12345677/mail-barvy-radku"
    static let enabledKey = "update.enabled"

    static var updatesEnabled: Bool {
        get {
            guard let value = UserDefaults.standard.string(forKey: enabledKey) else { return true }
            return value == "1"
        }
        set {
            UserDefaults.standard.set(newValue ? "1" : "0", forKey: enabledKey)
        }
    }

    static var currentVersionText: String {
        let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        return text(from: parseVersion(raw) ?? [0, 0, 0])
    }

    private let lock = NSLock()
    private var busy = false
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 600
        config.httpAdditionalHeaders = [
            "User-Agent": "MailBarvyRadku-Updater",
            "X-GitHub-Api-Version": "2022-11-28"
        ]
        session = URLSession(configuration: config)
    }

    func startAutomaticChecks(onStatus: @escaping (String) -> Void) {
        schedule(after: 45, onStatus: onStatus)
    }

    func check(manual: Bool, completion: @escaping (_ message: String, _ installing: Bool) -> Void) {
        if !begin() {
            completion("Kontrola aktualizace už běží.", false)
            return
        }

        Task.detached {
            let result = await self.checkCore(manual: manual)
            DispatchQueue.main.async {
                self.end()
                completion(result.message, result.installing)
                if result.installing {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    private func begin() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if busy { return false }
        busy = true
        return true
    }

    private func end() {
        lock.lock()
        busy = false
        lock.unlock()
    }

    private func schedule(after seconds: TimeInterval, onStatus: @escaping (String) -> Void) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.check(manual: false) { message, installing in
                if installing {
                    onStatus(message)
                }
            }
            self?.schedule(after: 24 * 60 * 60, onStatus: onStatus)
        }
    }

    private func checkCore(manual: Bool) async -> (message: String, installing: Bool) {
        if !manual && !Self.updatesEnabled {
            log("Automatické aktualizace jsou vypnuté.")
            return ("Automatické aktualizace jsou vypnuté.", false)
        }

        let current = Self.parseVersion(Self.currentVersionText) ?? [0, 0, 0]
        log("Kontrola aktualizací pro \(Self.repo), nainstalováno \(Self.text(from: current)).")

        let fetched: Release
        do {
            fetched = try await fetchLatest()
        } catch {
            log("Nepodařilo se načíst release: \(error.localizedDescription)")
            return (error.localizedDescription, false)
        }

        guard let latest = fetched.version else {
            return ("Release má neplatný tag (\(fetched.tag)).", false)
        }
        if !isNewer(latest, than: current) {
            let message = "Máte aktuální verzi \(Self.text(from: current))."
            log("\(message) Nejnovější je \(Self.text(from: latest)).")
            return (message, false)
        }
        guard let assetURL = fetched.assetURL, let assetName = fetched.assetName else {
            log("Release \(fetched.tag) nemá zip balíček.")
            return ("Release \(fetched.tag) nemá zip balíček.", false)
        }

        log("Stahuji aktualizaci \(fetched.tag).")
        do {
            try await downloadAndInstall(assetURL: assetURL, assetName: assetName, tag: fetched.tag)
        } catch {
            log("Aktualizace selhala: \(error.localizedDescription)")
            return ("Aktualizace selhala: \(error.localizedDescription)", false)
        }

        let message = "Instaluji verzi \(Self.text(from: latest)). Aplikace se za chvíli restartuje."
        log(message)
        return (message, true)
    }

    private func fetchLatest() async throws -> Release {
        guard let url = URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest") else {
            throw UpdateError("Adresa GitHubu je neplatná.")
        }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 {
            throw UpdateError("GitHub vrátil 404 — repo nebo release neexistuje, případně ještě není veřejné.")
        }
        if status == 403 {
            throw UpdateError("GitHub API odmítlo požadavek (limit). Zkuste to později.")
        }
        if !(200..<300).contains(status) {
            throw UpdateError("GitHub API odpovědělo \(status).")
        }

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw UpdateError("GitHub vrátil nečitelnou odpověď.")
        }
        let tag = root["tag_name"] as? String ?? ""
        var assetURL: URL?
        var assetName: String?
        let assets = root["assets"] as? [[String: Any]] ?? []
        for asset in assets {
            let name = asset["name"] as? String ?? ""
            let lower = name.lowercased()
            guard lower.hasSuffix("-mac.zip") || lower.hasSuffix("mac.zip") else { continue }
            assetName = name
            if let browser = asset["browser_download_url"] as? String {
                assetURL = URL(string: browser)
            }
            break
        }
        return Release(tag: tag, version: Self.parseVersion(tag), assetURL: assetURL, assetName: assetName)
    }

    private func downloadAndInstall(assetURL: URL, assetName: String, tag: String) async throws {
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("mail-barvy-radku-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let zipURL = work.appendingPathComponent(assetName)
        var request = URLRequest(url: assetURL)
        if assetURL.host?.contains("api.github.com") == true {
            request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        }
        let (temp, response) = try await session.download(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw UpdateError("Stažení vrátilo \(status).")
        }
        try FileManager.default.moveItem(at: temp, to: zipURL)

        let extract = work.appendingPathComponent("content", isDirectory: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-xk", zipURL.path, extract.path]
        try unzip.run()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0 else {
            throw UpdateError("Zip se nepodařilo rozbalit.")
        }

        guard let source = findApp(in: extract) else {
            throw UpdateError("V archivu chybí aplikace.")
        }
        guard let script = scriptURL(in: source) else {
            throw UpdateError("Chybí aktualizace.sh.")
        }
        let runtimeScript = work.appendingPathComponent("aktualizace.sh")
        try FileManager.default.copyItem(at: script, to: runtimeScript)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runtimeScript.path)

        let destination = Bundle.main.bundleURL
        let logURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/mail-barvy-radku-update.log")
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = [
            "-c",
            "nohup /bin/sh \"$1\" \"$2\" \"$3\" >> \"$4\" 2>&1 &",
            "sh",
            runtimeScript.path,
            source.path,
            destination.path,
            logURL.path
        ]
        launcher.standardOutput = FileHandle.nullDevice
        launcher.standardError = FileHandle.nullDevice
        try launcher.run()
        launcher.waitUntilExit()
        guard launcher.terminationStatus == 0 else {
            throw UpdateError("Nepodařilo se spustit aktualizaci.")
        }
        log("Spuštěna aktualizace na \(tag).")
    }

    private func findApp(in directory: URL) -> URL? {
        let preferred = directory.appendingPathComponent("Mail barvy řádku.app")
        if FileManager.default.fileExists(atPath: preferred.appendingPathComponent("Contents/MacOS/MailBarvyRadku").path) {
            return preferred
        }
        let children = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        if let match = children.first(where: isAppBundle) {
            return match
        }
        for child in children {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue else { continue }
            if child.pathExtension == "app" { continue }
            if let nested = findApp(in: child) {
                return nested
            }
        }
        return nil
    }

    private func isAppBundle(_ url: URL) -> Bool {
        url.pathExtension == "app" &&
            FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/MacOS/MailBarvyRadku").path)
    }

    private func scriptURL(in app: URL) -> URL? {
        let inApp = app.appendingPathComponent("Contents/Resources/aktualizace.sh")
        if FileManager.default.fileExists(atPath: inApp.path) { return inApp }
        return Bundle.main.url(forResource: "aktualizace", withExtension: "sh")
    }

    private static func parseVersion(_ text: String) -> [Int]? {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.lowercased().hasPrefix("v") { raw.removeFirst() }
        let pieces = raw.split(separator: ".")
        guard (1...3).contains(pieces.count) else { return nil }
        var numbers: [Int] = []
        for piece in pieces {
            guard let number = Int(piece), number >= 0 else { return nil }
            numbers.append(number)
        }
        while numbers.count < 3 { numbers.append(0) }
        return numbers
    }

    private static func text(from version: [Int]) -> String {
        let parts = version.count >= 3 ? version : version + Array(repeating: 0, count: 3 - version.count)
        return "\(parts[0]).\(parts[1]).\(parts[2])"
    }

    private func isNewer(_ latest: [Int], than current: [Int]) -> Bool {
        for index in 0..<3 {
            let left = index < latest.count ? latest[index] : 0
            let right = index < current.count ? current[index] : 0
            if left != right { return left > right }
        }
        return false
    }

    private func log(_ text: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/mail-barvy-radku.log")
        let line = "\(Date()) \(text)\n"
        guard let data = line.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: url.path),
           let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }

    private struct Release {
        var tag: String
        var version: [Int]?
        var assetURL: URL?
        var assetName: String?
    }

    private struct UpdateError: LocalizedError {
        var message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
