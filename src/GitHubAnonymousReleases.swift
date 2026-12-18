import CryptoKit
import Foundation

/// Veřejné GitHub Releases — anonymně, s povinným SHA256SUMS (vzór Scanner/Seznam).
enum GitHubAnonymousReleases {
    static let owner = "shaman12345677"
    static let repo = "mail-barvy-radku"
    static let repoFull = "\(owner)/\(repo)"
    static let releasesURL = "https://github.com/\(repoFull)/releases"
    static let releasesLatestHTML = "\(releasesURL)/latest"
    static let releasesAPI = "https://api.github.com/repos/\(repoFull)/releases/latest"
    static let userAgent = "MailBarvyRadku-Updater"

    static let expectedAppName = "Mail barvy řádku.app"
    static let expectedExecutable = "MailBarvyRadku"

    private static let allowedHosts: Set<String> = [
        "github.com",
        "api.github.com",
        "objects.githubusercontent.com",
        "github-releases.githubusercontent.com",
        "release-assets.githubusercontent.com",
    ]

    struct Offer {
        var version: String
        var tag: String
        var assetName: String
        var assetURL: URL
        var sha256: String
    }

    struct HTTPResult {
        var statusCode: Int
        var headers: [AnyHashable: Any]
        var body: Data
        var url: URL
    }

    enum ReleaseError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            switch self {
            case .message(let text): return text
            }
        }
    }

  // MARK: - Public

    static func lookupOffer(currentVersion: String) async throws -> Offer? {
        var htmlError: Error?
        do {
            return try await lookupViaHTML(currentVersion: currentVersion)
        } catch {
            htmlError = error
            log("HTML/download cesta selhala: \(error.localizedDescription)")
        }
        do {
            return try await lookupViaAPI(currentVersion: currentVersion)
        } catch {
            let a = error.localizedDescription
            let b = htmlError.map { $0.localizedDescription } ?? "?"
            throw ReleaseError.message(
                "Kontrola aktualizace selhala.\nBez API: \(b)\nAPI: \(a)"
            )
        }
    }

    static func isAllowedURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        if allowedHosts.contains(host) { return true }
        if host == "githubusercontent.com" || host.hasSuffix(".githubusercontent.com") { return true }
        return false
    }

    static func isSafeAssetName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 180 else { return false }
        guard name.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else { return false }
        let lower = name.lowercased()
        return lower.hasSuffix(".dmg") || lower.hasSuffix("-mac.zip") || lower == "mac.zip"
    }

    static func releaseDownloadURL(tag: String, fileName: String) -> URL {
        let t = tag.hasPrefix("v") ? tag : "v\(tag)"
        let encoded = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileName
        return URL(string: "\(releasesURL)/download/\(t)/\(encoded)")!
    }

    static func sha256Hex(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func unpackedApp(package: URL, work: URL) throws -> URL {
        let lower = package.pathExtension.lowercased()
        if lower == "zip" {
            let dest = work.appendingPathComponent("unzipped", isDirectory: true)
            try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
            try safeExtractZip(package, into: dest)
            guard let app = findApp(in: dest) else {
                throw ReleaseError.message("V zipu chybí \(expectedAppName).")
            }
            try assertInside(app, workspace: dest)
            return app
        }
        if lower == "dmg" {
            let mount = work.appendingPathComponent("mnt", isDirectory: true)
            try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
            let attach = Process()
            attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            attach.arguments = ["attach", package.path, "-nobrowse", "-readonly", "-mountpoint", mount.path]
            try attach.run()
            attach.waitUntilExit()
            defer {
                let detach = Process()
                detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
                detach.arguments = ["detach", mount.path, "-force"]
                try? detach.run()
                detach.waitUntilExit()
            }
            guard attach.terminationStatus == 0 else {
                throw ReleaseError.message("DMG se nepodařilo připojit.")
            }
            guard let app = findApp(in: mount) else {
                throw ReleaseError.message("V DMG chybí \(expectedAppName).")
            }
            try assertInside(app, workspace: mount)
            let copy = work.appendingPathComponent(expectedAppName, isDirectory: true)
            let ditto = Process()
            ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            ditto.arguments = [app.path, copy.path]
            try ditto.run()
            ditto.waitUntilExit()
            guard ditto.terminationStatus == 0 else {
                throw ReleaseError.message("Kopírování z DMG selhalo.")
            }
            return copy
        }
        throw ReleaseError.message("Nepodporovaný typ balíčku (\(package.pathExtension)).")
    }

  // MARK: - Lookup

    private static func lookupViaHTML(currentVersion: String) async throws -> Offer? {
        let tag = try await resolveLatestTagViaHTML()
        let sumsURL = releaseDownloadURL(tag: tag, fileName: "SHA256SUMS")
        let hashes = try await fetchSHA256Sums(from: sumsURL)
        return try offerFromHashes(tag: tag, hashes: hashes, currentVersion: currentVersion)
    }

    private static func lookupViaAPI(currentVersion: String) async throws -> Offer? {
        guard let apiURL = URL(string: releasesAPI) else {
            throw ReleaseError.message("Neplatná API adresa.")
        }
        let data = try await githubData(url: apiURL, accept: "application/vnd.github+json")
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ReleaseError.message("GitHub vrátil nečitelnou odpověď.")
        }
        let tag = root["tag_name"] as? String ?? ""
        guard !tag.isEmpty else { throw ReleaseError.message("Release nemá tag.") }
        let latest = stripVersion(tag)
        guard isNewer(latest, than: currentVersion) else { return nil }

        let assets = root["assets"] as? [[String: Any]] ?? []
        let sumsURL = releaseDownloadURL(tag: tag, fileName: "SHA256SUMS")
        let hashes: [String: String]
        do {
            hashes = try await fetchSHA256Sums(from: sumsURL)
        } catch {
            guard let sumsAsset = assets.first(where: {
                ($0["name"] as? String)?.uppercased() == "SHA256SUMS"
            }),
            let browser = sumsAsset["browser_download_url"] as? String,
            let url = URL(string: browser) else {
                throw ReleaseError.message(
                    "Release postrádá soubor SHA256SUMS. Bez něj update odmítám."
                )
            }
            hashes = try await fetchSHA256Sums(from: url)
        }

        guard let assetName = pickMacAssetName(from: Array(hashes.keys)) else {
            throw ReleaseError.message(
                "Je dostupná verze \(latest), ale release nemá vhodný macOS balíček (.dmg / *-mac.zip)."
            )
        }
        guard isSafeAssetName(assetName) else {
            throw ReleaseError.message("Neplatný název macOS balíčku: \(assetName).")
        }
        let expected = hashes[assetName] ?? hashes[assetName.lowercased()]
        guard let hash = expected else {
            throw ReleaseError.message("Chybí SHA256 v SHA256SUMS pro \(assetName).")
        }
        let url = releaseDownloadURL(tag: tag, fileName: assetName)
        try assertRepoScoped(url)
        return Offer(version: latest, tag: tag, assetName: assetName, assetURL: url, sha256: hash)
    }

    private static func offerFromHashes(
        tag: String,
        hashes: [String: String],
        currentVersion: String
    ) throws -> Offer? {
        let latest = stripVersion(tag)
        guard isNewer(latest, than: currentVersion) else { return nil }
        guard let assetName = pickMacAssetName(from: Array(hashes.keys)) else {
            throw ReleaseError.message(
                "Je dostupná verze \(latest), ale release nemá vhodný macOS balíček (.dmg / *-mac.zip)."
            )
        }
        guard isSafeAssetName(assetName) else {
            throw ReleaseError.message("Neplatný název macOS balíčku: \(assetName).")
        }
        guard let hash = hashes[assetName] ?? hashes[assetName.lowercased()] else {
            throw ReleaseError.message("Chybí SHA256 v SHA256SUMS pro \(assetName).")
        }
        let url = releaseDownloadURL(tag: tag, fileName: assetName)
        try assertRepoScoped(url)
        return Offer(version: latest, tag: tag, assetName: assetName, assetURL: url, sha256: hash)
    }

  // MARK: - HTTP

    private static func githubData(url: URL, accept: String) async throws -> Data {
        try assertRepoScoped(url)
        var current = url
        for _ in 0..<8 {
            var first = try await requestOnce(url: current, method: "GET", accept: accept)
            if let next = redirectLocation(status: first.statusCode, headers: first.headers, base: current) {
                guard let nextURL = URL(string: next), isAllowedURL(nextURL) else {
                    throw ReleaseError.message("Redirect mimo allowlist.")
                }
                current = nextURL
                try assertRepoScoped(current)
                continue
            }
            var bodyText = String(data: first.body, encoding: .utf8) ?? ""
            if isRateLimit(status: first.statusCode, headers: first.headers, body: bodyText) {
                throw ReleaseError.message(rateLimitMessage(status: first.statusCode, headers: first.headers))
            }
            if first.statusCode == 401 || first.statusCode == 403 {
                first = try await requestOnce(url: current, method: "GET", accept: accept)
                bodyText = String(data: first.body, encoding: .utf8) ?? ""
                if let next = redirectLocation(status: first.statusCode, headers: first.headers, base: current) {
                    guard let nextURL = URL(string: next), isAllowedURL(nextURL) else {
                        throw ReleaseError.message("Redirect mimo allowlist.")
                    }
                    current = nextURL
                    continue
                }
                if isRateLimit(status: first.statusCode, headers: first.headers, body: bodyText) {
                    throw ReleaseError.message(rateLimitMessage(status: first.statusCode, headers: first.headers))
                }
                if first.statusCode == 401 || first.statusCode == 403 {
                    throw ReleaseError.message(
                        "GitHub odpověděl HTTP \(first.statusCode). Repozitář je veřejný — updater nepoužívá token."
                    )
                }
            }
            guard (200..<300).contains(first.statusCode) else {
                throw ReleaseError.message("GitHub odpověděl \(first.statusCode).")
            }
            return first.body
        }
        throw ReleaseError.message("Příliš mnoho redirectů při načítání release.")
    }

    private static func resolveLatestTagViaHTML() async throws -> String {
        var current = URL(string: releasesLatestHTML)!
        for _ in 0..<8 {
            try assertRepoScoped(current)
            var res = try await requestOnce(url: current, method: "HEAD", accept: "text/html")
            var next = redirectLocation(status: res.statusCode, headers: res.headers, base: current)
            if next == nil && (res.statusCode == 405 || res.statusCode == 403 || res.statusCode == 301 || res.statusCode == 302) {
                res = try await requestOnce(url: current, method: "GET", accept: "text/html")
                next = redirectLocation(status: res.statusCode, headers: res.headers, base: current)
            }
            if let next, let nextURL = URL(string: next) {
                try assertRepoScoped(nextURL)
                if let tag = try? tagFromReleasesURL(nextURL) {
                    return tag
                }
                current = nextURL
                continue
            }
            if (200..<300).contains(res.statusCode) {
                // URLSession automaticky sleduje redirect — tag je v res.url, ne v původním …/latest.
                for candidate in [res.url, current] {
                    if let tag = try? tagFromReleasesURL(candidate) {
                        return tag
                    }
                }
                throw ReleaseError.message(
                    "Nepodařilo se zjistit tag z finální adresy \(res.url.absoluteString)."
                )
            }
            throw ReleaseError.message("Nelze načíst releases/latest (HTTP \(res.statusCode)).")
        }
        throw ReleaseError.message("Příliš mnoho redirectů při zjišťování latest tagu.")
    }

    private static func fetchSHA256Sums(from url: URL) async throws -> [String: String] {
        try assertRepoScoped(url)
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("mail-barvy-sha256sums-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: temp) }
        try await downloadFile(from: url, to: temp)
        let text = try String(contentsOf: temp, encoding: .utf8)
        let parsed = parseSHA256Sums(text)
        guard !parsed.isEmpty else {
            throw ReleaseError.message("SHA256SUMS je prázdný nebo ve špatném formátu.")
        }
        return parsed
    }

    private static func downloadFile(from url: URL, to dest: URL) async throws {
        try assertRepoScoped(url)
        var lastCode = 0
        for attempt in 0..<2 {
            var current = url
            for _ in 0..<8 {
                var req = URLRequest(url: current)
                req.httpMethod = "GET"
                req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
                req.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
                req.setValue(nil, forHTTPHeaderField: "Authorization")
                let (tmp, response) = try await URLSession.shared.download(for: req)
                let http = response as? HTTPURLResponse
                let code = http?.statusCode ?? 0
                lastCode = code
                if let loc = http?.value(forHTTPHeaderField: "Location"), [301, 302, 303, 307, 308].contains(code) {
                    guard let next = URL(string: loc, relativeTo: current), isAllowedURL(next) else {
                        try? FileManager.default.removeItem(at: tmp)
                        throw ReleaseError.message("Redirect stahování mimo allowlist.")
                    }
                    current = next
                    try? FileManager.default.removeItem(at: tmp)
                    continue
                }
                if isRateLimit(status: code, headers: http?.allHeaderFields ?? [:], body: "") {
                    try? FileManager.default.removeItem(at: tmp)
                    throw ReleaseError.message(rateLimitMessage(status: code, headers: http?.allHeaderFields ?? [:]))
                }
                if code == 401 || code == 403 {
                    try? FileManager.default.removeItem(at: tmp)
                    break
                }
                guard (200..<300).contains(code) else {
                    try? FileManager.default.removeItem(at: tmp)
                    throw ReleaseError.message("Stažení selhalo (HTTP \(code)).")
                }
                if let final = http?.url, !isAllowedURL(final) {
                    try? FileManager.default.removeItem(at: tmp)
                    throw ReleaseError.message("Finální adresa stahování není na allowlistu.")
                }
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
                return
            }
            if attempt == 0 && (lastCode == 401 || lastCode == 403) {
                continue
            }
            throw ReleaseError.message("Stažení selhalo (HTTP \(lastCode)).")
        }
        throw ReleaseError.message("Stažení selhalo (HTTP \(lastCode)).")
    }

    private static func requestOnce(url: URL, method: String, accept: String) async throws -> HTTPResult {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(accept, forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue(nil, forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, let finalURL = http.url else {
            throw ReleaseError.message("Síťová chyba.")
        }
        return HTTPResult(statusCode: http.statusCode, headers: http.allHeaderFields, body: data, url: finalURL)
    }

  // MARK: - Parse / pick

    static func parseSHA256Sums(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(whereSeparator: { $0.isWhitespace })
            guard parts.count >= 2 else { continue }
            let hash = parts[0].lowercased()
            guard hash.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil else { continue }
            var name = String(parts[1])
            if name.hasPrefix("*") || name.hasPrefix("?") { name.removeFirst() }
            if let base = name.split(separator: "/").last ?? name.split(separator: "\\").last {
                name = String(base)
            }
            guard !name.isEmpty else { continue }
            result[name] = hash
            result[name.lowercased()] = hash
        }
        return result
    }

    private static func pickMacAssetName(from names: [String]) -> String? {
        let usable = names.filter { name in
            let lower = name.lowercased()
            if lower == "sha256sums" { return false }
            if lower.hasSuffix(".blockmap") || lower.hasSuffix(".yml") || lower.hasSuffix(".yaml") { return false }
            if lower.contains("win") || lower.hasSuffix(".exe") { return false }
            return lower.hasSuffix(".dmg") || lower.hasSuffix(".zip")
        }
        guard !usable.isEmpty else { return nil }
        return usable.max { rankMacAsset($0) < rankMacAsset($1) }
    }

    private static func rankMacAsset(_ name: String) -> Int {
        let lower = name.lowercased()
        var score = 0
        if lower.hasSuffix(".dmg") { score += 40 }
        if lower.hasSuffix(".zip") { score += 20 }
        if lower.contains("notarized") { score += 10 }
        if lower.contains("mail-barvy") || lower.contains("-mac.") { score += 5 }
        return score
    }

  // MARK: - Zip / paths

    private static func safeExtractZip(_ zip: URL, into dest: URL) throws {
        let script = Bundle.main.url(forResource: "safe-unzip", withExtension: "py")
            ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/safe-unzip.py")
        var pythonPath = script.path
        if !FileManager.default.fileExists(atPath: pythonPath) {
            // vývoj / test mimo .app bundle
            let dev = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("scripts/safe-unzip.py")
            if FileManager.default.fileExists(atPath: dev.path) {
                pythonPath = dev.path
            } else {
                throw ReleaseError.message("Chybí scripts/safe-unzip.py pro bezpečné rozbalení.")
            }
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = [pythonPath, zip.path, dest.path]
        let err = Pipe()
        proc.standardOutput = Pipe()
        proc.standardError = err
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "?"
            throw ReleaseError.message("Zip obsahuje nebezpečné cesty: \(msg.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    private static func findApp(in directory: URL) -> URL? {
        let preferred = directory.appendingPathComponent(expectedAppName)
        if isAppBundle(preferred) { return preferred }
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey]
        ) else { return nil }
        if let match = children.first(where: { $0.lastPathComponent == expectedAppName && isAppBundle($0) }) {
            return match
        }
        for child in children {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue else { continue }
            if child.pathExtension == "app" { continue }
            if let nested = findApp(in: child) { return nested }
        }
        return nil
    }

    private static func isAppBundle(_ url: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: url.appendingPathComponent("Contents/MacOS/\(expectedExecutable)").path
        )
    }

    private static func assertInside(_ target: URL, workspace: URL) throws {
        let root = workspace.resolvingSymlinksInPath().standardizedFileURL.path
        let path = target.resolvingSymlinksInPath().standardizedFileURL.path
        guard path == root || path.hasPrefix(root + "/") else {
            throw ReleaseError.message("Cesta aktualizace opouští pracovní adresář.")
        }
    }

  // MARK: - Helpers

    /// Ověří, že URL patří našemu GitHub repu (web i API cesty).
    static func assertRepoScoped(_ url: URL) throws {
        guard isAllowedURL(url) else {
            throw ReleaseError.message("Nepovolený hostitel aktualizace: \(url.host ?? "?").")
        }
        let host = url.host?.lowercased() ?? ""
        let parts = url.path.split(separator: "/").map(String.init)
        if host == "api.github.com" {
            // /repos/<owner>/<repo>/releases/latest
            guard parts.count >= 3, parts[0].lowercased() == "repos" else { return }
            let o = parts[1].lowercased()
            let r = parts[2].lowercased().replacingOccurrences(of: ".git", with: "")
            guard o == owner.lowercased(), r == repo.lowercased() else {
                throw ReleaseError.message("Aktualizace musí pocházet z \(repoFull).")
            }
            return
        }
        if host == "github.com" {
            guard parts.count >= 2 else { return }
            let o = parts[0].lowercased()
            let r = parts[1].lowercased().replacingOccurrences(of: ".git", with: "")
            guard o == owner.lowercased(), r == repo.lowercased() else {
                throw ReleaseError.message("Aktualizace musí pocházet z \(repoFull).")
            }
        }
    }

    static func tagFromReleasesURL(_ url: URL) throws -> String {
        let path = url.path
        guard let range = path.range(of: "/releases/tag/") else {
            throw ReleaseError.message("Nepodařilo se zjistit tag z \(url.absoluteString).")
        }
        let tag = String(path[range.upperBound...])
            .split(separator: "/").first.map(String.init) ?? ""
        guard !tag.isEmpty else {
            throw ReleaseError.message("Prázdný tag v release URL.")
        }
        return tag.removingPercentEncoding ?? tag
    }

    private static func redirectLocation(status: Int, headers: [AnyHashable: Any], base: URL) -> String? {
        guard [301, 302, 303, 307, 308].contains(status) else { return nil }
        let loc = headers.first { key, _ in
            String(describing: key).lowercased() == "location"
        }?.value as? String
        guard let loc, !loc.isEmpty else { return nil }
        return URL(string: loc, relativeTo: base)?.absoluteString
    }

    private static func isRateLimit(status: Int, headers: [AnyHashable: Any], body: String) -> Bool {
        if status == 429 { return true }
        if status != 403 { return false }
        if remainingFromHeaders(headers) == 0 { return true }
        let lower = body.lowercased()
        return lower.contains("rate limit") || lower.contains("api rate limit exceeded")
    }

    private static func remainingFromHeaders(_ headers: [AnyHashable: Any]) -> Int? {
        for (key, value) in headers {
            if String(describing: key).lowercased() == "x-ratelimit-remaining" {
                return Int("\(value)")
            }
        }
        return nil
    }

    private static func resetFromHeaders(_ headers: [AnyHashable: Any]) -> Date? {
        for (key, value) in headers {
            if String(describing: key).lowercased() == "x-ratelimit-reset" {
                if let sec = Double("\(value)") {
                    return Date(timeIntervalSince1970: sec)
                }
            }
        }
        return nil
    }

    private static func rateLimitMessage(status: Int, headers: [AnyHashable: Any]) -> String {
        var when = ""
        if let reset = resetFromHeaders(headers) {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "cs_CZ")
            fmt.timeZone = TimeZone(identifier: "Europe/Prague")
            fmt.dateStyle = .short
            fmt.timeStyle = .medium
            when = " Limit se obnoví kolem \(fmt.string(from: reset)) (Europe/Prague)."
        }
        return "GitHub API rate limit (HTTP \(status), anonymně max 60/h na IP).\(when) Zkusím fallback bez API."
    }

    static func stripVersion(_ tag: String) -> String {
        var text = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("v") { text.removeFirst() }
        return text
    }

    static func isNewer(_ latest: String, than current: String) -> Bool {
        let l = parseVersion(latest) ?? [0, 0, 0]
        let c = parseVersion(current) ?? [0, 0, 0]
        for i in 0..<3 {
            let left = i < l.count ? l[i] : 0
            let right = i < c.count ? c[i] : 0
            if left != right { return left > right }
        }
        return false
    }

  static func parseVersion(_ text: String) -> [Int]? {
        let pieces = stripVersion(text).split(separator: ".")
        guard (1...3).contains(pieces.count) else { return nil }
        var numbers: [Int] = []
        for piece in pieces {
            guard let number = Int(piece.filter(\.isNumber)), number >= 0 else { return nil }
            numbers.append(number)
        }
        while numbers.count < 3 { numbers.append(0) }
        return numbers
    }

    private static func log(_ text: String) {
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
}