import AppKit
import Foundation

final class UpdateChecker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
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
        return text(from: GitHubAnonymousReleases.parseVersion(raw) ?? [0, 0, 0])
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
            "X-GitHub-Api-Version": "2022-11-28",
        ]
        config.urlCredentialStorage = nil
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
                if installing { onStatus(message) }
            }
            self?.schedule(after: 24 * 60 * 60, onStatus: onStatus)
        }
    }

    private func checkCore(manual: Bool) async -> (message: String, installing: Bool) {
        if !manual && !Self.updatesEnabled {
            log("Automatické aktualizace jsou vypnuté.")
            return ("Automatické aktualizace jsou vypnuté.", false)
        }

        let current = Self.currentVersionText
        log("Kontrola aktualizací pro \(GitHubAnonymousReleases.repoFull), nainstalováno \(current).")

        let offer: GitHubAnonymousReleases.Offer
        do {
            guard let found = try await GitHubAnonymousReleases.lookupOffer(currentVersion: current) else {
                let message = "Máte aktuální verzi \(current)."
                log(message)
                return (message, false)
            }
            offer = found
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            log("Nepodařilo se načíst release: \(message)")
            return (message, false)
        }

        log("Stahuji \(offer.assetName) pro \(offer.tag).")
        do {
            try await downloadAndInstall(offer: offer)
        } catch {
            let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            log("Aktualizace selhala: \(text)")
            return ("Aktualizace selhala: \(text)", false)
        }

        let message = "Instaluji verzi \(offer.version). Aplikace se za chvíli restartuje."
        log(message)
        return (message, true)
    }

    private func downloadAndInstall(offer: GitHubAnonymousReleases.Offer) async throws {
        guard GitHubAnonymousReleases.isAllowedURL(offer.assetURL) else {
            throw UpdateError("Adresa ke stažení není na allowlistu.")
        }
        guard GitHubAnonymousReleases.isSafeAssetName(offer.assetName) else {
            throw UpdateError("Neplatný název balíčku.")
        }

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("mail-barvy-radku-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        var keepWorkDirectory = false
        defer {
            if !keepWorkDirectory { try? FileManager.default.removeItem(at: work) }
        }

        let packageURL = work.appendingPathComponent(offer.assetName)
        try await downloadAsset(from: offer.assetURL, to: packageURL)

        let actual = try GitHubAnonymousReleases.sha256Hex(of: packageURL).lowercased()
        guard actual == offer.sha256.lowercased() else {
            throw UpdateError("SHA-256 staženého souboru neodpovídá SHA256SUMS (očekáváno \(offer.sha256.prefix(12))…).")
        }

        let source = try GitHubAnonymousReleases.unpackedApp(package: packageURL, work: work)
        try verifyUpdateBundle(source)

        guard let trustedScript = Bundle.main.url(forResource: "aktualizace", withExtension: "sh"),
              FileManager.default.fileExists(atPath: trustedScript.path) else {
            throw UpdateError("Chybí důvěryhodný aktualizace.sh v instalaci.")
        }
        let runtimeScript = work.appendingPathComponent("aktualizace.sh")
        try FileManager.default.copyItem(at: trustedScript, to: runtimeScript)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runtimeScript.path)

        let destination = installDestinationURL()
        if destination.path.hasPrefix("/Applications/") {
            if ProcessInfo.processInfo.environment["MAIL_BARVY_RADKU_BLOCK_APPS_UPDATE"] == "1"
                || ProcessInfo.processInfo.environment["CI"] == "true" {
                throw UpdateError(
                    "Test režim: aktualizace aplikace v /Applications je zakázaná. " +
                    "Spusť kopii mimo /Applications nebo nastav MAIL_BARVY_RADKU_UPDATE_DEST."
                )
            }
        }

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
            logURL.path,
        ]
        launcher.standardOutput = FileHandle.nullDevice
        launcher.standardError = FileHandle.nullDevice
        try launcher.run()
        launcher.waitUntilExit()
        guard launcher.terminationStatus == 0 else {
            throw UpdateError("Nepodařilo se spustit aktualizaci.")
        }
        keepWorkDirectory = true
        log("Spuštěna aktualizace \(offer.tag) → \(destination.path)")
    }

    private func downloadAsset(from url: URL, to dest: URL) async throws {
        var request = URLRequest(url: url)
        request.setValue("MailBarvyRadku-Updater", forHTTPHeaderField: "User-Agent")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        request.setValue(nil, forHTTPHeaderField: "Authorization")

        let (temp, response) = try await session.download(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        if status == 401 || status == 403 {
            var retry = URLRequest(url: url)
            retry.setValue("MailBarvyRadku-Updater", forHTTPHeaderField: "User-Agent")
            retry.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
            let (temp2, response2) = try await session.download(for: retry)
            let code2 = (response2 as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code2) else {
                throw UpdateError("Stažení vrátilo \(code2).")
            }
            if let final = (response2 as? HTTPURLResponse)?.url,
               !GitHubAnonymousReleases.isAllowedURL(final) {
                throw UpdateError("Finální adresa není na allowlistu.")
            }
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: temp2, to: dest)
            return
        }
        guard (200..<300).contains(status) else {
            throw UpdateError("Stažení vrátilo \(status).")
        }
        if let final = http?.url, !GitHubAnonymousReleases.isAllowedURL(final) {
            throw UpdateError("Finální adresa není na allowlistu.")
        }
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: temp, to: dest)
    }

    private func installDestinationURL() -> URL {
        if let raw = ProcessInfo.processInfo.environment["MAIL_BARVY_RADKU_UPDATE_DEST"],
           !raw.isEmpty {
            return URL(fileURLWithPath: raw, isDirectory: true)
        }
        return Bundle.main.bundleURL
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let url = request.url, GitHubAnonymousReleases.isAllowedURL(url) else {
            completionHandler(nil)
            return
        }
        var clean = request
        clean.setValue(nil, forHTTPHeaderField: "Authorization")
        completionHandler(clean)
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

    private static func text(from version: [Int]) -> String {
        let parts = version.count >= 3 ? version : version + Array(repeating: 0, count: 3 - version.count)
        return "\(parts[0]).\(parts[1]).\(parts[2])"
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

    private struct UpdateError: LocalizedError {
        var message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}