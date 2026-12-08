import SwiftUI
import UniformTypeIdentifiers

// MARK: - CertificatesView

struct CertificatesView: View {
    @StateObject private var dataManager  = AppDataManager.shared
    var embeddedInSettings: Bool = false

    // Which import type the next picker selection belongs to
    enum PickerMode { case p12, mobileprovision }
    @State private var pickerMode: PickerMode = .p12

    @State private var isImporting        = false
    @State private var importStatus       = ""
    @State private var importError: String?
    @State private var showImportError    = false
    @State private var selectedCertID: UUID?

    @State private var presentedSheet: CertificateSheet?

    private enum CertificateSheet: Identifiable {
        case diagnostics, localPicker
        var id: String {
            switch self {
            case .diagnostics: return "diagnostics"
            case .localPicker: return "localPicker"
            }
        }
    }
    @State private var pendingLocalCertURL: URL?

    // Use specific UTTypes for each file type to ensure proper file selection
    private var p12ContentTypes: [UTType] {
        // UTTypes are optional — identifiers like "com.microsoft.pfx" are not
        // guaranteed to resolve on every OS version. Never force-unwrap here;
        // compactMap drops any identifier that fails to resolve.
        [
            UTType("com.rsa.pkcs-12"),
            UTType("com.microsoft.pfx"),
            UTType(filenameExtension: "p12"),
            UTType(filenameExtension: "pfx"),
            .data
        ].compactMap { $0 }
    }
    
    private var mobileProvisionContentTypes: [UTType] {
        [
            UTType("com.apple.mobileprovision"),
            UTType(filenameExtension: "mobileprovision"),
            .data
        ].compactMap { $0 }
    }

    var body: some View {
        certificateContent
            .sheet(item: $presentedSheet, onDismiss: finishPresentation) { sheet in
                switch sheet {
                case .diagnostics:
                    NavigationStack { DiagnosticsView() }
                case .localPicker:
                    LocalCertificatePickerView { url in
                        pendingLocalCertURL = url
                    }
                }
            }
            .alert("Import Failed", isPresented: $showImportError, presenting: importError) { _ in
                Button("View Import Log") { presentedSheet = .diagnostics }
                Button("OK", role: .cancel) {}
            } message: { msg in Text(msg) }
    }

    @ViewBuilder
    private var certificateContent: some View {
        // This view is pushed from Settings as well as presented directly.
        // Keep its title and toolbar in both cases so an existing certificate
        // never hides the Import P12 / Add Profile controls.
        certificatesContent
            .appNavigationTitle("Certificates")
            .appNavigationStyle()
            .toolbar { toolbarContent }
            .onAppear {
                // Proves navigation from Settings actually completed, which is
                // what separates a tap problem from an import problem.
                ImportDiagnostics.shared.logSection("CERTIFICATES SCREEN APPEARED")
                ImportDiagnostics.shared.logCheck(
                    "screen state",
                    "embeddedInSettings=\(embeddedInSettings) existingCerts=\(dataManager.certificates.count)"
                )
            }
    }

    private var certificatesContent: some View {
        ZStack {
            ThemeManager.shared.backgroundView.allowsHitTesting(false)
            Group {
                if dataManager.certificates.isEmpty {
                    EmptyStateView(
                        icon: "checkmark.shield",
                        title: "No Certificates",
                        message: "Import a .p12 certificate and a\n.mobileprovision profile to start signing.",
                        actionTitle: "Import P12",
                        action: { openPicker(.p12) }
                    )
                } else {
                    certificateList
                }
            }

            if isImporting {
                LoadingOverlay(message: importStatus.isEmpty ? "Importing…" : importStatus)
            }
        }
    }

    // MARK: - Assistant

    private var certificatesAssistantSummary: String {
        let certs = dataManager.certificates.count
        let validCerts = dataManager.certificates.filter { !$0.isExpired }.count
        let profileCount = dataManager.certificates.flatMap { $0.provisioningProfiles }.count
        return "Certificates view: \(certs) certificate(s), \(validCerts) valid, \(profileCount) provisioning profile(s)."
    }

    // MARK: - Open picker helper

    private func openPicker(_ mode: PickerMode) {
        pickerMode = mode
        // Presented from UIKit (SystemDocumentPicker) rather than SwiftUI's
        // .fileImporter: the SwiftUI presentation was being requested and then
        // silently dropped, which left no callback and no error to report.
        // The P12 list includes a generic data fallback for Files providers;
        // provisioning profiles retain the broad .item match.
        let contentTypes = mode == .p12 ? p12ContentTypes : [.item]
        SystemDocumentPicker.shared.present(
            contentTypes: contentTypes,
            allowsMultiple: false,
            caller: "certificates.\(mode == .p12 ? "p12" : "profile")"
        ) { result in
            handlePickerResult(result)
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button {
                    openPicker(.p12)
                } label: {
                    Label("Import P12 Certificate", systemImage: "key.fill")
                }
                .accessibilityIdentifier("certificates.importP12")
                if !dataManager.certificates.isEmpty {
                    Button {
                        selectedCertID = dataManager.certificates.first?.id
                        openPicker(.mobileprovision)
                    } label: {
                        Label("Add Provisioning Profile", systemImage: "doc.text.badge.plus")
                    }
                    .accessibilityIdentifier("certificates.importProfile")
                }

                Divider()

                // Bypasses the system document picker entirely. If the picker is
                // what is failing, this still imports from the app's own storage.
                Button {
                    ImportDiagnostics.shared.log("certificates: open in-app file chooser")
                    presentedSheet = .localPicker
                } label: {
                    Label("Choose from App Files", systemImage: "folder.badge.gearshape")
                }
                .accessibilityIdentifier("certificates.importFromAppFiles")
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(AppColors.accent)
            }
            .accessibilityLabel("Add Certificate")
            .accessibilityIdentifier("certificates.add")
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                ImportDiagnostics.shared.log("certificates: open diagnostics viewer")
                presentedSheet = .diagnostics
            } label: {
                Image(systemName: ImportDiagnostics.shared.failureCount > 0
                      ? "exclamationmark.triangle"
                      : "stethoscope")
                    .foregroundColor(ImportDiagnostics.shared.failureCount > 0
                                     ? AppColors.warning
                                     : AppColors.secondaryText)
            }
            .accessibilityLabel("Import Diagnostics")
            .accessibilityIdentifier("certificates.diagnostics")
        }
        ToolbarItem(placement: .primaryAction) {
            TabAssistantButton(sourceView: "Certificates", summary: certificatesAssistantSummary)
        }
    }

    // MARK: - Certificate List

    private var certificateList: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                ForEach(dataManager.certificates) { cert in
                    CertificateCard(
                        cert: cert,
                        onAddProfile: {
                            selectedCertID = cert.id
                            openPicker(.mobileprovision)
                        },
                        onDelete: {
                            withAnimation { dataManager.removeCertificate(cert) }
                        }
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .scrollContentBackground(.hidden)
        .background(AppColors.background)
    }

    // MARK: - Unified Picker Handler

    private func handlePickerResult(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let e):
            let code = (e as NSError).code
            if code == NSUserCancelledError || code == -1 {
                ImportDiagnostics.shared.logCheck(
                    "certificates: picker cancelled by user",
                    "\(code) (no file chosen — this is not an app error)"
                )
            } else {
                ImportDiagnostics.shared.logError("certificates: picker returned failure", error: e)
                showError("Could not open file: \(e.localizedDescription)")
            }

        case .success(let urls):
            ImportDiagnostics.shared.log(
                "certificates: picker returned success",
                "count=\(urls.count) mode=\(pickerMode == .p12 ? "p12" : "mobileprovision")"
            )
            guard let url = urls.first else {
                ImportDiagnostics.shared.noteFailure(
                    "certificates: picker returned an empty selection",
                    "The picker reported success but delivered no URL."
                )
                return
            }
            ImportDiagnostics.shared.logFileFacts("certificates: selected URL", url: url)

            switch pickerMode {
            case .p12:
                importLocalCertificate(url)

            case .mobileprovision:
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                
                do {
                    let localURL = try StorageManager.shared.storeMobileProvision(from: url)
                    importProvisioningProfile(fromLocalURL: localURL)
                } catch {
                    showError("Failed to copy provisioning profile to sandbox: \(error.localizedDescription)")
                }
            }
        }
    }

    private func finishPresentation() {
        if let url = pendingLocalCertURL {
            pendingLocalCertURL = nil
            importLocalCertificate(url)
        }
    }

    /// Copies a certificate already stored in the app container and opens the
    /// password sheet for it. Used by the in-app file chooser.
    private func importLocalCertificate(_ url: URL) {
        guard ["p12", "pfx"].contains(url.pathExtension.lowercased()) else {
            showError("Choose a .p12 or .pfx identity containing the certificate and its private key. Add .mobileprovision files using Add Provisioning Profile.")
            return
        }
        do {
            // All entry points share the root password/progress presentation.
            try FileImporter.shared.prepareCertificateImport(from: url)
        } catch {
            ImportDiagnostics.shared.logError("certificates: copy app-local p12", error: error)
            showError("Failed to prepare certificate: \(error.localizedDescription)")
        }
    }

    // MARK: - Provisioning Profile Import

    private func importProvisioningProfile(fromLocalURL url: URL) {
        isImporting  = true
        importStatus = "Reading profile…"

        Task.detached(priority: .userInitiated) {
            do {
                let profile = try ProvisioningProfileParser.parse(at: url.path)

                // Attach to selected cert or the first valid one
                let targetID = await MainActor.run {
                    selectedCertID
                        ?? AppDataManager.shared.certificates.first { !$0.isExpired }?.id
                        ?? AppDataManager.shared.certificates.first?.id
                }

                await MainActor.run {
                    if let id = targetID {
                        AppDataManager.shared.addProfile(profile, toCertificate: id)
                        isImporting = false
                    } else {
                        isImporting = false
                        // No certificate exists to attach the profile to — surface
                        // it instead of silently dropping the import.
                        try? FileManager.default.removeItem(at: url)
                        showError("Import a .p12 certificate first, then add provisioning profiles.")
                    }
                }

            } catch {
                try? FileManager.default.removeItem(at: url)
                
                await MainActor.run {
                    isImporting = false
                    showError("Failed to import profile: \(error.localizedDescription)")
                }
            }
        }
    }


    // MARK: - Error

    private func showError(_ msg: String) {
        importError    = msg
        showImportError = true
    }
}

// MARK: - Import Errors

// Using shared ProvisioningProfileParser.ProfileError

// MARK: - Certificate Card

struct CertificateCard: View {
    let cert: Certificate
    let onAddProfile: () -> Void
    let onDelete: () -> Void
    @State private var isExpanded = false

    var body: some View {
        VStack(spacing: 0) {
            // ── Header row ──────────────────────────────────────────────────────
            Button {
                withAnimation(.easeOut(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 14) {
                    // Status icon
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(expiryColor.opacity(0.12))
                            .frame(width: 44, height: 44)
                        Image(systemName: cert.isExpired ? "xmark.shield" : "checkmark.shield")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundColor(expiryColor)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(cert.name)
                                .font(AppFont.headline)
                                .foregroundColor(AppColors.primaryText)
                                .lineLimit(1)
                            if cert.isExpired {
                                StatusBadge(text: "EXPIRED", color: AppColors.destructive, filled: true)
                            } else if cert.daysUntilExpiry < 14 {
                                StatusBadge(text: "EXPIRING", color: AppColors.warning)
                            }
                        }
                        HStack(spacing: 10) {
                            Label(cert.teamID.isEmpty ? "—" : cert.teamID,
                                  systemImage: "person.badge.key")
                                .font(AppFont.small)
                                .foregroundColor(AppColors.secondaryText)
                            Label(cert.certType.displayName, systemImage: cert.certType.iconName)
                                .font(AppFont.small)
                                .foregroundColor(AppColors.secondaryText)
                        }
                        Text("Expires \(cert.expirationDate.formatted(date: .abbreviated, time: .omitted))")
                            .font(AppFont.small)
                            .foregroundColor(AppColors.disabledText)
                    }

                    Spacer()

                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(AppColors.disabledText)
                }
                .padding(14)
            }
            .buttonStyle(PlainButtonStyle())

            // ── Expanded: provisioning profiles ────────────────────────────────
            if isExpanded {
                VStack(spacing: 0) {
                    AppDivider(leadingPadding: 14)

                    if cert.provisioningProfiles.isEmpty {
                        HStack(spacing: 10) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 13))
                                .foregroundColor(AppColors.disabledText)
                            Text("No provisioning profiles attached")
                                .font(AppFont.caption)
                                .foregroundColor(AppColors.disabledText)
                            Spacer()
                            Button(action: onAddProfile) {
                                Label("Add", systemImage: "plus")
                                    .font(AppFont.caption)
                                    .foregroundColor(AppColors.accent)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                    } else {
                        ForEach(cert.provisioningProfiles) { profile in
                            ProvisioningProfileRow(profile: profile)
                            if profile.id != cert.provisioningProfiles.last?.id {
                                AppDivider(leadingPadding: 14)
                            }
                        }

                        AppDivider(leadingPadding: 14)
                        Button(action: onAddProfile) {
                            HStack {
                                Image(systemName: "plus.circle")
                                    .font(.system(size: 13))
                                Text("Add Profile")
                                    .font(AppFont.caption)
                            }
                            .foregroundColor(AppColors.accent)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(AppColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(AppColors.cardBorder, lineWidth: 1))
        .swipeActions(edge: .trailing) {
            Button(role: .destructive, action: onDelete) {
                Label("Delete", systemImage: "trash")
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    private var expiryColor: Color {
        AppColors.expiryColor(daysLeft: cert.daysUntilExpiry)
    }
}

// MARK: - Provisioning Profile Row

struct ProvisioningProfileRow: View {
    let profile: ProvisioningProfile

    var body: some View {
        HStack(spacing: 12) {
            AccentIconBackground(
                systemName: "doc.text",
                size: 32, iconSize: 14,
                color: profile.isExpired ? AppColors.destructive : AppColors.secondaryText
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(profile.name)
                    .font(AppFont.caption)
                    .foregroundColor(AppColors.primaryText)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(profile.bundleID)
                        .font(AppFont.small)
                        .foregroundColor(AppColors.secondaryText)
                        .lineLimit(1)
                    if profile.isWildcard {
                        StatusBadge(text: "Wildcard", color: AppColors.gold)
                    }
                    if profile.isExpired {
                        StatusBadge(text: "Expired", color: AppColors.destructive, filled: true)
                    }
                }
            }

            Spacer()

            Text("Exp. \(profile.expirationDate.formatted(date: .abbreviated, time: .omitted))")
                .font(AppFont.small)
                .foregroundColor(AppColors.disabledText)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - P12 Password Entry Sheet

/// Small sheet shown after picking a .p12 from the Files app.
/// Presented as a sheet (not an alert) so it reliably appears after the
/// document picker finishes dismissing.
struct P12PasswordEntryView: View {
    let fileName: String
    let onCancel: () -> Void
    let onImport: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(ThemeManager.shared.accentColor.opacity(0.12))
                        .frame(width: 56, height: 56)
                    Image(systemName: "key.fill")
                        .font(.system(size: 22))
                        .foregroundColor(ThemeManager.shared.accentColor)
                }

                Text("Certificate Password")
                    .font(AppFont.headline)
                    .foregroundColor(AppColors.primaryText)

                Text(fileName)
                    .font(AppFont.small)
                    .foregroundColor(AppColors.secondaryText)
                    .lineLimit(1)

                SecureField("Password (leave blank if none)", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .onSubmit { importAction() }
                    .padding(.horizontal, 24)

                Text("Passwordless certificates work with an empty password.")
                    .font(AppFont.caption)
                    .foregroundColor(AppColors.disabledText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)

                Spacer()
            }
            .padding(.top, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppColors.background)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        onCancel()
                        dismiss()
                    }
                    .foregroundColor(AppColors.secondaryText)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import", action: importAction)
                        .fontWeight(.semibold)
                        .foregroundColor(ThemeManager.shared.accentColor)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func importAction() {
        let pw = password
        onImport(pw)
        dismiss()
    }
}

#Preview {
    NavigationStack { CertificatesView() }
}
