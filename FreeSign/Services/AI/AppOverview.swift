import Foundation

// MARK: - App Overview

/// Cross-tab awareness for the Lab Assistant.
///
/// The assistant is reachable from every primary tab, and each conversation is
/// anchored to the tab that opened it. These helpers add just enough app-wide
/// information for the model to answer "where do I find X" questions:
///
/// - `navigationSummary` describes FreeSign's fixed tab layout. It contains no
///   user data, so it is safe to always include in the system prompt.
/// - `activitySummary(_:)` describes app-wide item counts. Counts are user
///   data, so callers must only include it when the user enabled context
///   sharing (`AISettings.shared.sendContextByDefault`).
enum AppOverview {
    /// Non-identifying counts of what currently exists in the app database.
    struct ActivityCounts: Equatable {
        var importedApps = 0
        var signedApps = 0
        var certificates = 0
        var expiredCertificates = 0
        var sources = 0
        var sourceApps = 0
        var files = 0
        var localModelFiles = 0
    }

    /// The fixed FreeSign tab layout. Static text only — never user data.
    static let navigationSummary = """
    - Library: imported (unsigned) IPAs, app inspection, properties, and signing entry points.
    - Sources: configured IPA repositories; add or remove repositories and browse their app feeds.
    - Apps: every app aggregated across all configured repositories, with search and sorting.
    - Files: the app's Documents workspace; browse and manage files, including IPAs, P12/PFX certificates, provisioning profiles, plists, dylibs, and local model files.
    - AI: AI Workstation with chat, active provider switching, saved conversations, and provider settings.
    - Settings: theme, appearance, default tab, behavior toggles, developer options, certificate management, and Lab Assistant AI provider configuration (endpoints, models, API keys).
    - Signing: launched from Library or Apps, signs an imported IPA with a selected certificate and profile.
    - Every tab's toolbar has a brain icon that opens the Lab Assistant with that tab's context.
    """

    /// Renders app-wide counts as a bounded, single-block prompt section.
    static func activitySummary(_ counts: ActivityCounts) -> String {
        var lines = [
            "- Imported (unsigned) apps: \(counts.importedApps)",
            "- Signed apps: \(counts.signedApps)",
            "- Certificates: \(counts.certificates) (\(counts.expiredCertificates) expired)",
            "- Repositories: \(counts.sources)",
            "- Apps across repositories: \(counts.sourceApps)",
            "- Files in workspace: \(counts.files)",
            "- Local model files: \(counts.localModelFiles)"
        ]
        lines.append("- Lab Assistant provider configured: \(AISettings.shared.hasActiveProvider ? "yes" : "no")")
        return lines.joined(separator: "\n")
    }

    /// Reads counts from the shared app database. Only aggregate numbers are
    /// returned — no names, URLs, identifiers, or file contents.
    static func liveCounts(from dataManager: AppDataManager) -> ActivityCounts {
        ActivityCounts(
            importedApps: dataManager.importedApps.count,
            signedApps: dataManager.installedApps.count,
            certificates: dataManager.certificates.count,
            expiredCertificates: dataManager.certificates.filter { $0.isExpired }.count,
            sources: dataManager.sources.count,
            sourceApps: dataManager.sources.reduce(0) { $0 + $1.apps.count },
            files: dataManager.files.count,
            localModelFiles: dataManager.files.filter { $0.isLocalModelFile }.count
        )
    }
}
