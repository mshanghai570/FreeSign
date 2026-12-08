import Foundation
import SwiftUI
import UIKit
import os

// MARK: - ImportDiagnostics

/// Persistent, on-device diagnostics trail for the file and certificate import
/// flows. FreeSign is normally sideloaded, so a debugger is rarely attached;
/// this writes a timestamped log to the app's Documents folder instead. The log
/// is reachable three ways: the in-app viewer (Settings → Import Diagnostics),
/// the share sheet, and the Files app (UIFileSharingEnabled is on, so
/// Documents/Diagnostics/import-diagnostics.log is user-visible).
///
/// Every entry records the call site (file:line) so a trail reads as an actual
/// execution path rather than a pile of messages.
final class ImportDiagnostics: ObservableObject {
    static let shared = ImportDiagnostics()

    /// Newest last. Mirrors what is on disk.
    @Published private(set) var lines: [String] = []

    /// The most recent failure, surfaced in the viewer header so the reason is
    /// visible without scrolling.
    @Published private(set) var lastError: String?

    /// Count of failed stages in this session, for the badge in the viewer.
    @Published private(set) var failureCount = 0

    private let fm = FileManager.default
    private let queue = DispatchQueue(label: "com.freesign.import-diagnostics", qos: .utility)
    private let maxStoredLines = 4000
    private var didWriteHeader = false
    private var sessionStarted = false

    private static let console = Logger(subsystem: "com.freesign.app", category: "import")

    private static let timestampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private static let sessionFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private init() {}

    // MARK: - Locations

    private var documentsURL: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    var logDirectoryURL: URL {
        documentsURL.appendingPathComponent("Diagnostics", isDirectory: true)
    }

    var logFileURL: URL {
        logDirectoryURL.appendingPathComponent("import-diagnostics.log")
    }

    // MARK: - Session

    /// Writes the environment header once per launch and loads any log that
    /// already exists, so a second launch continues the trail instead of
    /// erasing the evidence from the first.
    func beginSessionIfNeeded() {
        guard !sessionStarted else { return }
        sessionStarted = true

        loadExistingLines()

        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"

        logSection("SESSION START")
        raw("app \(version) (\(build)) · iOS \(UIDevice.current.systemVersion) · \(deviceModel())")
        raw("bundle: \(Bundle.main.bundlePath)")
        raw("documents: \(documentsURL.path)")
        raw("log file: \(logFileURL.path)")
    }

    private func deviceModel() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let identifier = withUnsafeBytes(of: &systemInfo.machine) { raw -> String in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
        return identifier.isEmpty ? UIDevice.current.model : identifier
    }

    // MARK: - Core logging

    /// Records a stage in a flow. `stage` should read as an action
    /// ("certificate picker returned success"); `detail` carries the data.
    func log(
        _ stage: String,
        _ detail: String = "",
        file: String = #fileID,
        line: Int = #line
    ) {
        if !sessionStarted { beginSessionIfNeeded() }
        let source = file.split(separator: "/").last.map(String.init) ?? file
        let suffix = detail.isEmpty ? "" : " — \(detail)"
        let entry = "[\(Self.timestampFormatter.string(from: Date()))] \(source):\(line)  \(stage)\(suffix)"
        append(entry)
        Self.console.debug("\(entry, privacy: .public)")
    }

    /// Records a failure with the full `NSError` surface, which is what makes
    /// the difference between "it didn't work" and a fixable cause.
    func logError(
        _ stage: String,
        error: Error,
        file: String = #fileID,
        line: Int = #line
    ) {
        let ns = error as NSError
        let detail = "\(ns.domain) code=\(ns.code) \"\(ns.localizedDescription)\""
            + (ns.userInfo.isEmpty ? "" : " userInfo=\(redact(ns.userInfo))")
        log("⛔️ \(stage)", detail, file: file, line: line)
        DispatchQueue.main.async {
            self.lastError = "\(stage): \(ns.localizedDescription)"
            self.failureCount += 1
        }
    }

    /// Records a failure that has no `Error` to unwrap (for example a callback
    /// that fired with nothing in it), so it still shows up as a problem.
    func noteFailure(_ stage: String, _ message: String) {
        log("⛔️ \(stage)", message)
        DispatchQueue.main.async {
            self.lastError = "\(stage): \(message)"
            self.failureCount += 1
        }
    }

    /// Records a value that is not itself an error but explains the state a
    /// decision was made from (extension, size, existence, scoped access).
    func logCheck(
        _ stage: String,
        _ detail: String,
        file: String = #fileID,
        line: Int = #line
    ) {
        log("• \(stage)", detail, file: file, line: line)
    }

    func logSection(_ title: String) {
        if !sessionStarted { beginSessionIfNeeded() }
        let entry = "───────── \(title) · \(Self.sessionFormatter.string(from: Date())) ─────────"
        append(entry)
        Self.console.debug("\(entry, privacy: .public)")
    }

    /// Writes a line that is part of the environment header rather than a flow.
    private func raw(_ text: String) {
        append(text)
        Self.console.debug("\(text, privacy: .public)")
    }

    /// Password values must never land in a log file.
    private func redact(_ userInfo: [String: Any]) -> String {
        userInfo
            .filter { $0.key != "NSLocalizedFailureReason" || !"\($0.value)".isEmpty }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ", ")
    }

    // MARK: - Export

    var exportText: String {
        lines.joined(separator: "\n")
    }

    var failedLineCount: Int {
        lines.filter { $0.contains("⛔️") }.count
    }

    /// Writes a snapshot next to the live log and returns it, for the share
    /// sheet. A copy is used so sharing cannot truncate the live trail.
    func makeShareableCopy() -> URL? {
        let target = logDirectoryURL.appendingPathComponent("import-diagnostics-snapshot.log")
        do {
            try ensureDirectory()
            try exportText.write(to: target, atomically: true, encoding: .utf8)
            return target
        } catch {
            logError("write diagnostics snapshot", error: error)
            return nil
        }
    }

    func clear() {
        DispatchQueue.main.async {
            self.lines.removeAll()
            self.lastError = nil
            self.failureCount = 0
        }
        queue.async { [weak self] in
            guard let self else { return }
            try? self.fm.removeItem(at: self.logFileURL)
            self.didWriteHeader = false
        }
        logSection("LOG CLEARED")
    }

    // MARK: - Storage

    private func append(_ entry: String) {
        DispatchQueue.main.async {
            self.lines.append(entry)
            if self.lines.count > self.maxStoredLines {
                self.lines.removeFirst(self.lines.count - self.maxStoredLines)
            }
        }
        queue.async { [weak self] in
            self?.writeToDisk(entry)
        }
    }

    private func ensureDirectory() throws {
        try fm.createDirectory(at: logDirectoryURL, withIntermediateDirectories: true)
    }

    private func writeToDisk(_ entry: String) {
        do {
            try ensureDirectory()
            if !fm.fileExists(atPath: logFileURL.path) {
                try Data().write(to: logFileURL)
            }
            let handle = try FileHandle(forWritingTo: logFileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((entry + "\n").utf8))
        } catch {
            // Nothing useful to do here without risking a log loop.
            Self.console.error("diagnostics write failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func loadExistingLines() {
        guard let data = try? Data(contentsOf: logFileURL),
              let text = String(data: data, encoding: .utf8),
              !text.isEmpty else { return }
        var restored = text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        // The previous session's trailer is always the last thing written.
        if restored.count > maxStoredLines {
            restored = Array(restored.suffix(maxStoredLines))
        }
        didWriteHeader = true
        DispatchQueue.main.async {
            self.lines = restored
        }
    }
}

// MARK: - Convenience

extension ImportDiagnostics {
    /// Logs a URL's identity in a single entry: extension, size, and whether
    /// the file is actually there. These are the values that decide whether an
    /// import can proceed.
    func logFileFacts(_ stage: String, url: URL) {
        let exists = FileManager.default.fileExists(atPath: url.path)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? nil
        let scoped = url.startAccessingSecurityScopedResource()
        if scoped { url.stopAccessingSecurityScopedResource() }
        logCheck(
            stage,
            "name=\"\(url.lastPathComponent)\" ext=\"\(url.pathExtension)\" "
            + "exists=\(exists) size=\(size.map(String.init) ?? "?") "
            + "isFileURL=\(url.isFileURL) securityScopedGranted=\(scoped) "
            + "path=\(url.path)"
        )
    }

    func logSuccess(_ stage: String, _ detail: String = "") {
        log("✅ \(stage)", detail)
    }
}
