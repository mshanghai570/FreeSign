import Foundation

// MARK: - Swift Extensions for ZSignWrapper

extension ZSignWrapper {
    /// Reads certificate information from a P12/PFX file.
    ///
    /// The Objective-C bridge method imports into Swift under the same name
    /// (`certificateInfo(fromP12:password:)`); calling it directly from a
    /// Swift method with that name would recurse into itself, so this wrapper
    /// uses a distinct name. Bridge errors and an unexpected nil result both
    /// become Swift errors so callers never silently continue with an invalid
    /// identity.
    static func readCertificateInfo(fromP12 p12Path: String, password: String?) throws -> [AnyHashable: Any] {
        // The engine is the only part of the import that can fail for reasons
        // the UI cannot see (wrong password, unreadable P12, missing key), so
        // its inputs and failure are always logged.
        var attributes = "path=\(p12Path) passwordProvided=\(!(password ?? "").isEmpty)"
        if let size = (try? FileManager.default.attributesOfItem(atPath: p12Path)[.size] as? Int64) ?? nil {
            attributes += " bytes=\(size)"
        }
        ImportDiagnostics.shared.logCheck("engine readCertificateInfo", attributes)

        do {
            let result: Any? = try certificateInfo(fromP12: p12Path, password: password)
            guard let dictionary = result as? [AnyHashable: Any] else {
                ImportDiagnostics.shared.noteFailure(
                    "engine returned no certificate dictionary",
                    "readCertificateInfo returned nil or an unexpected type."
                )
                throw NSError(
                    domain: "com.freesign.zsign",
                    code: -100,
                    userInfo: [NSLocalizedDescriptionKey: "The certificate could not be read."]
                )
            }
            return dictionary
        } catch {
            ImportDiagnostics.shared.logError("engine readCertificateInfo", error: error)
            throw error
        }
    }

    /// Signs an IPA with simplified parameters.
    static func signIPA(
        ipaPath: String,
        p12Path: String,
        password: String?,
        provPath: String?,
        bundleId: String? = nil,
        outputPath: String? = nil
    ) -> ZSignResult {
        signIPA(
            atPath: ipaPath,
            certPath: nil,
            pkeyPath: p12Path,
            provPath: provPath,
            password: password,
            bundleId: bundleId,
            bundleName: nil,
            bundleVersion: nil,
            outputPath: outputPath
        )
    }

    /// Signs an IPA while applying the supported `SigningOptions` directly in
    /// the native ZSign bundle operation. This keeps the UI options and the
    /// produced archive in sync rather than signing the original IPA after a
    /// separate, temporary modification attempt.
    static func signIPAWithOptions(
        ipaPath: String,
        certificatePath: String?,
        provisioningProfilePath: String?,
        entitlementsPath: String?,
        password: String?,
        options: SigningOptions,
        outputPath: String,
        iconPath: String? = nil
    ) -> ZSignResult {
        signIPAWithOptions(
            atPath: ipaPath,
            certPath: certificatePath,
            pkeyPath: certificatePath,
            provPath: provisioningProfilePath,
            entitlementsPath: entitlementsPath,
            password: password,
            bundleId: options.appIdentifier?.nonEmpty,
            bundleName: options.appName?.nonEmpty,
            bundleVersion: options.appVersion?.nonEmpty,
            outputPath: outputPath,
            dylibPaths: options.injectDylibs,
            removeDylibNames: options.removeDylibs,
            forceSign: options.forceResign,
            weakInject: options.weakInject,
            removeExtensions: options.removeExtensions,
            removeWatchApp: options.removeWatchApp,
            removeUISupportedDevices: options.removeUISupportedDevices,
            enableDocuments: options.enableDocuments,
            minOSVersion: options.minOSVersion?.nonEmpty,
            iconPath: iconPath,
            adHoc: options.isAdhoc
        )
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
