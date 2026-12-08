import Foundation

// MARK: - SourceFetchResult

struct SourceFetchResult: Identifiable {
    var id: String { url }
    let url: String
    let source: Source?
    let error: String?
    var succeeded: Bool { source != nil }
}

// MARK: - SourceFetcher

/// Actor-based service that downloads and parses IPA repository JSON feeds.
///
/// Supported formats:
///  • AltStore / SideStore   (apps[].versions[].downloadURL)
///  • Legacy AltStore        (apps[].downloadURL directly)
///  • Havoc / Flyinghead     (apps[].versions[] with different key names)
///  • Plain JSON array        ([{ name, bundleIdentifier, downloadURL }])
actor SourceFetcher {

    static let shared = SourceFetcher()

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest  = 20
        cfg.timeoutIntervalForResource = 60
        return URLSession(configuration: cfg)
    }()

    // MARK: - Public API

    /// Fetch and parse a single repository URL.
    func fetchSource(urlString: String) async -> SourceFetchResult {
        guard let url = URL(string: urlString),
              url.scheme == "http" || url.scheme == "https"
        else {
            return SourceFetchResult(url: urlString, source: nil, error: "Invalid URL.")
        }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                return SourceFetchResult(url: urlString, source: nil, error: "HTTP \(code).")
            }
            let source = try parse(data: data, sourceURL: urlString)
            return SourceFetchResult(url: urlString, source: source, error: nil)
        } catch let err as SourceParseError {
            return SourceFetchResult(url: urlString, source: nil, error: err.localizedDescription)
        } catch {
            return SourceFetchResult(url: urlString, source: nil, error: error.localizedDescription)
        }
    }

    /// Fetch multiple URLs concurrently, returning one result per URL in the same order.
    func fetchSources(urlStrings: [String]) async -> [SourceFetchResult] {
        await withTaskGroup(of: (Int, SourceFetchResult).self) { group in
            for (i, url) in urlStrings.enumerated() {
                group.addTask { (i, await self.fetchSource(urlString: url)) }
            }
            var results = Array(repeating: SourceFetchResult(url: "", source: nil, error: nil),
                                count: urlStrings.count)
            for await (i, result) in group { results[i] = result }
            return results
        }
    }

    // MARK: - JSON Parsing

    private func parse(data: Data, sourceURL: String) throws -> Source {
        guard let raw = try? JSONSerialization.jsonObject(with: data) else {
            throw SourceParseError.invalidJSON
        }

        // ── Format A: plain array of apps ──────────────────────────────────
        if let appArray = raw as? [[String: Any]] {
            let apps = parseApps(appArray)
            let host = URL(string: sourceURL)?.host ?? sourceURL
            return Source(
                id: UUID(), name: host, url: sourceURL,
                iconURL: nil, description: nil,
                dateAdded: Date(), lastFetched: Date(),
                apps: apps
            )
        }

        // ── Format B: standard object with "apps" key ──────────────────────
        guard let dict = raw as? [String: Any] else { throw SourceParseError.unsupportedFormat }

        let name        = dict["name"]        as? String ?? dict["identifier"] as? String
                       ?? URL(string: sourceURL)?.host ?? sourceURL
        let description = dict["description"] as? String
        let iconURL     = dict["iconURL"]     as? String

        let rawApps = dict["apps"] as? [[String: Any]] ?? []
        let apps = parseApps(rawApps)

        return Source(
            id: UUID(), name: name, url: sourceURL,
            iconURL: iconURL, description: description,
            dateAdded: Date(), lastFetched: Date(),
            apps: apps
        )
    }

    private func parseApps(_ rawApps: [[String: Any]]) -> [SourceApp] {
        rawApps.compactMap { dict -> SourceApp? in
            // Required fields
            guard let name = dict["name"] as? String else { return nil }
            let bundleID = dict["bundleIdentifier"] as? String
                        ?? dict["bundleID"]         as? String
                        ?? dict["bundle_id"]        as? String
                        ?? ""

            // ── Resolve the latest version ─────────────────────────────────
            let (version, downloadURL, sizeBytes, versionDate, minOS) = resolveVersion(from: dict)

            guard !downloadURL.isEmpty else { return nil }

            let developer   = dict["developerName"]   as? String
                           ?? dict["developer"]        as? String
                           ?? dict["author"]           as? String
                           ?? "Unknown"

            let description = dict["localizedDescription"] as? String
                           ?? dict["description"]          as? String

            let iconURL = dict["iconURL"] as? String ?? dict["icon"] as? String
            let category = dict["category"] as? String

            return SourceApp(
                id:                   UUID(),
                name:                 name,
                bundleID:             bundleID,
                developerName:        developer,
                version:              version,
                versionDate:          versionDate,
                size:                 sizeBytes,
                iconURL:              iconURL,
                downloadURL:          downloadURL,
                localizedDescription: description,
                category:             category,
                minOSVersion:         minOS,
                permissions:          []
            )
        }
    }

    /// Extracts version/URL/size from both legacy (flat) and versioned (array) formats.
    private func resolveVersion(from dict: [String: Any])
        -> (version: String, downloadURL: String, size: Int64?, date: Date?, minOS: String?)
    {
        // ── Versioned format: versions[] ──────────────────────────────────
        if let versions = dict["versions"] as? [[String: Any]], let latest = versions.first {
            let ver  = latest["version"]     as? String ?? dict["version"] as? String ?? "1.0"
            let url  = latest["downloadURL"] as? String
                    ?? latest["download"]    as? String ?? ""
            let size = (latest["size"] as? Int64)
                    ?? (latest["size"] as? Int).map(Int64.init)
            let minOS = latest["minimumOSVersion"] as? String
                     ?? latest["minOSVersion"]      as? String
            let date = parseDate(latest["date"] as? String)
            return (ver, url, size, date, minOS)
        }

        // ── Legacy flat format ────────────────────────────────────────────
        let ver  = dict["version"]     as? String ?? "1.0"
        let url  = dict["downloadURL"] as? String
                ?? dict["download"]    as? String ?? ""
        let size = (dict["size"] as? Int64)
                ?? (dict["size"] as? Int).map(Int64.init)
        let minOS = dict["minimumOSVersion"] as? String
                 ?? dict["minOSVersion"]      as? String
        let date = parseDate(dict["versionDate"] as? String ?? dict["date"] as? String)
        return (ver, url, size, date, minOS)
    }

    // ISO-8601 and "YYYY-MM-DD" formats
    private let iso8601Formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate, .withDashSeparatorInDate]
        return f
    }()
    private let ymdFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f
    }()
    private func parseDate(_ s: String?) -> Date? {
        guard let s else { return nil }
        return iso8601Formatter.date(from: s) ?? ymdFormatter.date(from: s)
    }
}

// MARK: - URL Extraction Helper

extension SourceFetcher {
    /// Extracts all http(s):// URLs from arbitrary text using NSDataDetector.
    static func extractURLs(from text: String) -> [String] {
        guard let detector = try? NSDataDetector(
            types: NSTextCheckingResult.CheckingType.link.rawValue
        ) else { return [] }

        let range = NSRange(text.startIndex..., in: text)
        return detector
            .matches(in: text, range: range)
            .compactMap { match -> String? in
                guard let url = match.url,
                      url.scheme == "http" || url.scheme == "https"
                else { return nil }
                return url.absoluteString
            }
    }
}

// MARK: - Pasted Input Parsing

/// One repository discovered in pasted text: either a URL that still needs to
/// be fetched, or a complete AltStore/SideStore source JSON that can be added
/// directly without a network round-trip.
struct PastedRepositoryEntry: Identifiable, Equatable {
    enum Kind: Equatable {
        case repositoryURL(String)
        case inlineSource(json: String, name: String)
    }

    let id: UUID
    let kind: Kind

    var isInlineSource: Bool {
        if case .inlineSource = kind { return true }
        return false
    }
}

extension SourceFetcher {

    /// Stable pseudo-URL for sources added from pasted JSON. Refresh code
    /// recognizes the `inline:` scheme and skips re-fetching these sources.
    static func inlineSourceURL(id: UUID) -> String { "inline://\(id.uuidString)" }

    /// File extensions that identify a downloadable package rather than a
    /// repository feed. Pasted source JSON is full of these (every app's
    /// downloadURL); they must never be treated as repository URLs.
    private static let packageFileExtensions: Set<String> = [
        "ipa", "deb", "zip", "tar", "gz", "tgz", "xz", "bz2", "7z", "rar",
        "dmg", "pkg", "exe", "msi", "apk", "dylib", "so"
    ]

    static func isLikelyPackageURL(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString) else { return false }
        return packageFileExtensions.contains(url.pathExtension.lowercased())
    }

    /// Parses arbitrary pasted text into repository entries, in paste order.
    /// Accepts any mix of:
    ///  • Plain source URLs (one per line, or space/comma-separated)
    ///  • Cydia/Sileo-style repository lines: "deb https://host ./"
    ///  • JSON containing source URLs (e.g. {"sources": ["https://a/apps.json"]})
    ///  • AltStore / SideStore source JSON ({"name":…, "apps":[…]}) — added inline
    ///  • Legacy plain JSON arrays of app entries — added inline as one source
    ///  • JSON arrays of multiple source definitions — one inline source each
    /// App download links (…​.ipa, .deb, …) inside pasted JSON are never
    /// mistaken for repository URLs.
    static func parsePastedRepositories(from text: String) -> [PastedRepositoryEntry] {
        enum Chunk {
            case plain(String)
            case json(String)
        }

        var chunks: [Chunk] = []
        var plainBuffer = ""
        var jsonBuffer = ""
        var depth = 0
        var inString = false
        var isEscaped = false

        func flushPlain() {
            if !plainBuffer.isEmpty {
                chunks.append(.plain(plainBuffer))
                plainBuffer.removeAll()
            }
        }

        for ch in text {
            if depth == 0 {
                if ch == "{" || ch == "[" {
                    flushPlain()
                    depth = 1
                    inString = false
                    isEscaped = false
                    jsonBuffer.append(ch)
                } else {
                    plainBuffer.append(ch)
                }
            } else {
                jsonBuffer.append(ch)
                if isEscaped {
                    isEscaped = false
                } else if ch == "\\" {
                    isEscaped = true
                } else if ch == "\"" {
                    inString.toggle()
                } else if !inString {
                    if ch == "{" || ch == "[" {
                        depth += 1
                    } else if ch == "}" || ch == "]" {
                        depth -= 1
                        if depth == 0 {
                            chunks.append(.json(jsonBuffer))
                            jsonBuffer.removeAll()
                        }
                    }
                }
            }
        }
        // Unterminated JSON (e.g. prose containing a stray brace) is treated as
        // plain text so trailing URLs are not lost.
        flushPlain()

        var entries: [PastedRepositoryEntry] = []
        for chunk in chunks {
            switch chunk {
            case .plain(let text):
                extractURLsFromPlainText(text, into: &entries)
            case .json(let segment):
                handleJSONSegment(segment, into: &entries)
            }
        }
        return deduplicated(entries)
    }
}

// MARK: - Pasted Input Classification

extension SourceFetcher {

    /// Classifies one top-level JSON segment: a source definition becomes an
    /// inline entry; anything else only donates its http(s) string values.
    private static func handleJSONSegment(_ segment: String, into entries: inout [PastedRepositoryEntry]) {
        guard let raw = try? JSONSerialization.jsonObject(with: Data(segment.utf8)) else { return }

        if let dict = raw as? [String: Any] {
            if looksLikeSourceDefinition(dict) {
                entries.append(PastedRepositoryEntry(
                    id: UUID(),
                    kind: .inlineSource(json: segment, name: displayName(for: dict))
                ))
            } else {
                appendURLEntries(from: raw, into: &entries)
            }
            return
        }

        guard let array = raw as? [Any] else { return }
        let dicts = array.compactMap { $0 as? [String: Any] }
        guard dicts.count == array.count, !dicts.isEmpty else {
            appendURLEntries(from: raw, into: &entries)
            return
        }

        // An array of complete source definitions → one inline source each.
        if dicts.allSatisfy(looksLikeSourceDefinition) {
            for dict in dicts {
                guard let elementJSON = try? JSONSerialization.data(withJSONObject: dict),
                      let elementText = String(data: elementJSON, encoding: .utf8)
                else { continue }
                entries.append(PastedRepositoryEntry(
                    id: UUID(),
                    kind: .inlineSource(json: elementText, name: displayName(for: dict))
                ))
            }
            return
        }

        // A legacy plain array of app dicts → single inline source.
        if dicts.allSatisfy({ $0["downloadURL"] != nil || $0["download"] != nil }) {
            entries.append(PastedRepositoryEntry(
                id: UUID(),
                kind: .inlineSource(json: segment, name: "Pasted App List")
            ))
            return
        }

        appendURLEntries(from: raw, into: &entries)
    }

    /// An object counts as a source definition when it carries an `apps` array
    /// of dictionaries (AltStore/SideStore schema).
    private static func looksLikeSourceDefinition(_ dict: [String: Any]) -> Bool {
        dict["apps"] as? [[String: Any]] != nil
    }

    private static func displayName(for dict: [String: Any]) -> String {
        (dict["name"] as? String) ?? (dict["identifier"] as? String) ?? "Pasted Repository"
    }

    private static func appendURLEntries(from value: Any, into entries: inout [PastedRepositoryEntry]) {
        var candidates: [String] = []
        collectURLStrings(from: value, into: &candidates)
        for url in candidates where !isLikelyPackageURL(url) {
            entries.append(PastedRepositoryEntry(id: UUID(), kind: .repositoryURL(url)))
        }
    }

    private static func collectURLStrings(from value: Any, into urls: inout [String]) {
        switch value {
        case let string as String:
            let lowered = string.lowercased()
            if lowered.hasPrefix("http://") || lowered.hasPrefix("https://"),
               !urls.contains(string) {
                urls.append(string)
            }
        case let array as [Any]:
            array.forEach { collectURLStrings(from: $0, into: &urls) }
        case let dict as [String: Any]:
            dict.values.forEach { collectURLStrings(from: $0, into: &urls) }
        default:
            break
        }
    }
}

// MARK: - Pasted Text URL Extraction

extension SourceFetcher {

    private static func extractURLsFromPlainText(_ text: String, into entries: inout [PastedRepositoryEntry]) {
        // Cydia / Sileo repository lines ("deb https://host ./") are extracted by
        // regex, then masked with same-length spaces so the NSDataDetector pass
        // neither re-matches them nor mangles their URLs. Masking preserves
        // UTF-16 offsets, so candidates from both passes can be merged in
        // paste order.
        var candidates: [(location: Int, url: String)] = []
        let mutable = NSMutableString(string: text)
        let fullRange = NSRange(location: 0, length: mutable.length)

        if let debRegex = try? NSRegularExpression(pattern: #"(?i)\bdeb\s+(https?://[^\s,;"']+)"#) {
            for match in debRegex.matches(in: text, range: fullRange) {
                let capture = match.range(at: 1)
                guard capture.length > 0,
                      let r = Range(capture, in: text)
                else { continue }
                candidates.append((capture.location, String(text[r])))
                mutable.replaceCharacters(in: capture, with: String(repeating: " ", count: capture.length))
            }
        }

        if let detector = try? NSDataDetector(
            types: NSTextCheckingResult.CheckingType.link.rawValue
        ) {
            for match in detector.matches(in: mutable as String, range: fullRange) {
                guard let url = match.url,
                      url.scheme == "http" || url.scheme == "https"
                else { continue }
                candidates.append((match.range.location, url.absoluteString))
            }
        }

        var seen = Set<String>()
        for (_, url) in candidates.sorted(by: { $0.location < $1.location }) {
            guard !isLikelyPackageURL(url), seen.insert(url).inserted else { continue }
            entries.append(PastedRepositoryEntry(id: UUID(), kind: .repositoryURL(url)))
        }
    }

    private static func deduplicated(_ entries: [PastedRepositoryEntry]) -> [PastedRepositoryEntry] {
        var seenURLs = Set<String>()
        var seenJSON = Set<String>()
        var result: [PastedRepositoryEntry] = []
        for entry in entries {
            switch entry.kind {
            case .repositoryURL(let url):
                if seenURLs.insert(url).inserted { result.append(entry) }
            case .inlineSource(let json, _):
                if seenJSON.insert(json).inserted { result.append(entry) }
            }
        }
        return result
    }

    /// Parses a complete AltStore/SideStore source definition from pasted JSON
    /// — no network required. Accepts the standard object with an `apps` array
    /// or the legacy plain array of app entries. `sourceURL` must be the stable
    /// pseudo-URL from `inlineSourceURL(id:)` so refresh code can identify the
    /// resulting source.
    func parsePastedSource(
        jsonText: String,
        sourceURL: String,
        fallbackName: String = "Pasted Repository"
    ) throws -> Source {
        guard let raw = try? JSONSerialization.jsonObject(with: Data(jsonText.utf8)) else {
            throw SourceParseError.invalidJSON
        }

        if let appArray = raw as? [[String: Any]] {
            let apps = parseApps(appArray)
            guard !apps.isEmpty else { throw SourceParseError.unsupportedFormat }
            return Source(
                id: UUID(), name: fallbackName, url: sourceURL,
                iconURL: nil, description: "Added from pasted JSON",
                dateAdded: Date(), lastFetched: Date(),
                apps: apps
            )
        }

        guard let dict = raw as? [String: Any],
              let rawApps = dict["apps"] as? [[String: Any]]
        else { throw SourceParseError.unsupportedFormat }

        let apps = parseApps(rawApps)
        guard !apps.isEmpty else { throw SourceParseError.unsupportedFormat }

        return Source(
            id: UUID(),
            name: dict["name"] as? String ?? dict["identifier"] as? String ?? fallbackName,
            url: sourceURL,
            iconURL: dict["iconURL"] as? String,
            description: dict["description"] as? String,
            dateAdded: Date(),
            lastFetched: Date(),
            apps: apps
        )
    }
}

// MARK: - Errors

enum SourceParseError: LocalizedError {
    case invalidJSON, unsupportedFormat

    var errorDescription: String? {
        switch self {
        case .invalidJSON:       return "The response is not valid JSON."
        case .unsupportedFormat: return "Unrecognised repository format."
        }
    }
}
