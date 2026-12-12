import AppKit
import Foundation

final class UpdateChecker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let repo = "shaman12345677/mail-barvy-radku"
    static let enabledKey = "update.enabled"
    static let expectedAppName = "Mail barvy řádku.app"
    static let expectedExecutable = "MailBarvyRadku"

    /// Přesní hostitelé API / webu GitHubu.
    private static let allowedDownloadHosts: Set<String> = [
        "api.github.com",
        "github.com"
    ]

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
    private var session: URLSession!

    override init() {
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 600
        config.httpAdditionalHeaders = [
            "User-Agent": "MailBarvyRadku-Updater",
            "X-GitHub-Api-Version": "2022-11-28"
        ]
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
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
        guard Self.isAllowedDownloadURL(url) else {
            throw UpdateError("API adresa není na allowlistu.")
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
            guard Self.isSafeAssetName(name) else { continue }
            if let browser = asset["browser_download_url"] as? String,
               let candidate = URL(string: browser),
               Self.isAllowedDownloadURL(candidate) {
                assetName = name
                assetURL = candidate
                break
            }
        }
        return Release(tag: tag, version: Self.parseVersion(tag), assetURL: assetURL, assetName: assetName)
    }

    private func downloadAndInstall(assetURL: URL, assetName: String, tag: String) async throws {
        guard Self.isAllowedDownloadURL(assetURL) else {
            throw UpdateError("Adresa ke stažení není na allowlistu.")
        }
        guard Self.isSafeAssetName(assetName) else {
            throw UpdateError("Jméno balíčku je neplatné.")
        }

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("mail-barvy-radku-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        var keepWorkDirectory = false
        defer {
            if !keepWorkDirectory {
                try? FileManager.default.removeItem(at: work)
            }
        }

        let zipURL = work.appendingPathComponent(assetName)
        let workPath = work.resolvingSymlinksInPath().standardizedFileURL.path
        let zipPath = zipURL.resolvingSymlinksInPath().standardizedFileURL.path
        guard zipPath.hasPrefix(workPath + "/") else {
            throw UpdateError("Cíl zip souboru je mimo pracovní složku.")
        }

        var request = URLRequest(url: assetURL)
        if assetURL.host?.lowercased() == "api.github.com" {
            request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        }
        let (temp, response) = try await session.download(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw UpdateError("Stažení vrátilo \(status).")
        }
        if let finalURL = http?.url {
            guard Self.isAllowedDownloadURL(finalURL) else {
                throw UpdateError("Finální adresa stažení není na allowlistu.")
            }
        }
        try FileManager.default.moveItem(at: temp, to: zipURL)

        let extract = work.appendingPathComponent("content", isDirectory: true)
        try FileManager.default.createDirectory(at: extract, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-xk", zipURL.path, extract.path]
        try unzip.run()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0 else {
            throw UpdateError("Zip se nepodařilo rozbalit.")
        }

        try assertExtractedPathsSafe(root: extract)

        guard let source = findApp(in: extract) else {
            throw UpdateError("V archivu chybí aplikace.")
        }
        try assertPath(source, isInside: extract)
        try verifyUpdateBundle(source)

        // Spouštět jen důvěryhodný skript z už nainstalované aplikace, ne ze staženého zipu.
        guard let trustedScript = Bundle.main.url(forResource: "aktualizace", withExtension: "sh"),
              FileManager.default.fileExists(atPath: trustedScript.path) else {
            throw UpdateError("Chybí důvěryhodný aktualizace.sh v instalaci.")
        }
        let runtimeScript = work.appendingPathComponent("aktualizace.sh")
        try FileManager.default.copyItem(at: trustedScript, to: runtimeScript)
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
        // Skript běží na pozadí a potřebuje work/ (zdroj + skript) — nesmazat.
        keepWorkDirectory = true
        log("Spuštěna aktualizace na \(tag).")
    }

    // MARK: - URLSession redirects

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let url = request.url, Self.isAllowedDownloadURL(url) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    // MARK: - Validation helpers

    static func isAllowedDownloadURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" else { return false }
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if allowedDownloadHosts.contains(host) { return true }
        // CDN pro release assety (objects / release-assets / budoucí subdomény GitHubu).
        if host == "githubusercontent.com" || host.hasSuffix(".githubusercontent.com") {
            return true
        }
        return false
    }

    static func isSafeAssetName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 180 else { return false }
        guard name.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else { return false }
        let lower = name.lowercased()
        return lower.hasSuffix("-mac.zip") || lower == "mac.zip"
    }

    private func assertExtractedPathsSafe(root: URL) throws {
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            throw UpdateError("Nelze procházet rozbalený archiv.")
        }
        while let item = enumerator.nextObject() as? URL {
            let resolved = item.resolvingSymlinksInPath().standardizedFileURL.path
            if resolved != rootPath && !resolved.hasPrefix(rootPath + "/") {
                throw UpdateError("Archiv obsahuje soubory mimo cílovou složku.")
            }
        }
    }

    private func assertPath(_ url: URL, isInside root: URL) throws {
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard path == rootPath || path.hasPrefix(rootPath + "/") else {
            throw UpdateError("Aplikace v archivu je mimo cílovou složku.")
        }
    }

    private func verifyUpdateBundle(_ app: URL) throws {
        let verify = Process()
        verify.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        verify.arguments = ["--verify", "--deep", "--strict", app.path]
        verify.standardOutput = Pipe()
        verify.standardError = Pipe()
        try verify.run()
        verify.waitUntilExit()
        guard verify.terminationStatus == 0 else {
            throw UpdateError("Podpis aktualizace je neplatný.")
        }

        let newTeam = try teamIdentifier(of: app)
        if let currentTeam = try? teamIdentifier(of: Bundle.main.bundleURL) {
            guard newTeam == currentTeam else {
                throw UpdateError("Team ID aktualizace neodpovídá nainstalované aplikaci.")
            }
        }

        let spctl = Process()
        spctl.executableURL = URL(fileURLWithPath: "/usr/sbin/spctl")
        spctl.arguments = ["--assess", "--type", "execute", app.path]
        spctl.standardOutput = Pipe()
        spctl.standardError = Pipe()
        try spctl.run()
        spctl.waitUntilExit()
        guard spctl.terminationStatus == 0 else {
            throw UpdateError("Gatekeeper aktualizaci odmítl (chybí notarizace?).")
        }
    }

    private func teamIdentifier(of app: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["-dv", "--verbose=2", app.path]
        let err = Pipe()
        process.standardOutput = Pipe()
        process.standardError = err
        try process.run()
        process.waitUntilExit()
        let text = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("TeamIdentifier=") {
                let value = String(line.dropFirst("TeamIdentifier=".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if value.isEmpty || value == "not set" {
                    throw UpdateError("Aplikace nemá Team ID.")
                }
                return value
            }
        }
        throw UpdateError("Nepodařilo se přečíst Team ID.")
    }

    private func findApp(in directory: URL) -> URL? {
        let preferred = directory.appendingPathComponent(Self.expectedAppName)
        if isAppBundle(preferred) {
            return preferred
        }
        let children = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        if let match = children.first(where: { isAppBundle($0) && $0.lastPathComponent == Self.expectedAppName }) {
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
            FileManager.default.fileExists(
                atPath: url.appendingPathComponent("Contents/MacOS/\(Self.expectedExecutable)").path
            )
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
