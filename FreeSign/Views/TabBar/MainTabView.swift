import SwiftUI

enum AppTab: String, CaseIterable, Codable {
    case library, sources, apps, files, ai, settings

    var title: String {
        switch self {
        case .library: return "Library"
        case .sources: return "Sources"
        case .apps: return "Apps"
        case .files: return "Files"
        case .ai: return "AI"
        case .settings: return "Settings"
        }
    }

    var icon: String {
        switch self {
        case .library: return "square.on.square"
        case .sources: return "tray.and.arrow.down"
        case .apps: return "square.grid.2x2"
        case .files: return "folder"
        case .ai: return "brain"
        case .settings: return "gearshape"
        }
    }
}

struct MainTabView: View {
    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var fileImporter = FileImporter.shared

    /// Honors the Default Tab setting in App Settings.
    @State private var selectedTab: AppTab = Settings.shared.defaultTab

    /// The single presentation slot for import-related modals. iOS only allows
    /// one sheet per view; with two stacked `.sheet` modifiers, flipping both
    /// bindings in the same update (certificate import does exactly that:
    /// password sheet closes while the progress sheet opens) makes SwiftUI
    /// silently drop one of them — the import then appears to do nothing.
    @State private var activeImportSheet: ImportSheet?

    /// A certificate import whose password was submitted but that must wait
    /// until the password sheet has fully dismissed before starting (starting
    /// it earlier would present the progress sheet over a dismissing sheet,
    /// which iOS silently drops).
    @State private var deferredCertificateImport: (url: URL, password: String)?

    private enum ImportSheet: Identifiable {
        case progress(URL)
        case certificatePassword(url: URL, fileName: String)

        var id: String {
            switch self {
            case .progress(let url): return "progress-\(url.path)"
            case .certificatePassword(let url, _): return "p12-\(url.path)"
            }
        }
    }

    var body: some View {
        ZStack {
            NavigationStack { LibraryView() }
                .tabVisibility(selectedTab == .library)

            NavigationStack { SourcesView() }
                .tabVisibility(selectedTab == .sources)

            NavigationStack { AppsView() }
                .tabVisibility(selectedTab == .apps)

            FilesView(isActive: selectedTab == .files)
                .tabVisibility(selectedTab == .files)

            TabAssistantView(sourceView: "AI Workstation", summary: "General AI chat and assistance with FreeSign.", isWorkstation: true)
                .tabVisibility(selectedTab == .ai)

            NavigationStack { SettingsView() }
                .tabVisibility(selectedTab == .settings)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(AppTab.allCases, id: \.self) { tab in
                    Button {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        selectedTab = tab
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: tab.icon).font(.system(size: 20))
                            Text(tab.title).font(.caption2).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 49)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(selectedTab == tab ? theme.accentColor : AppColors.secondaryText)
                    .accessibilityLabel(tab.title)
                    .accessibilityIdentifier("tab.\(tab.rawValue)")
                    .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
                }
            }
            .background(.ultraThinMaterial)
        }
        .tint(theme.accentColor)
        .preferredColorScheme(.dark)
        // Keep hit testing scoped to controls; the background never consumes taps.
        .background(theme.backgroundView.allowsHitTesting(false))
        // NOTE: the root used to carry .withFileDrop() here. An .onDrop on the
        // app's root view installs a drop interaction across the whole screen,
        // which can swallow the first tap on every control. Drag-and-drop import
        // is better scoped to a tab that actually accepts files.
        .sheet(item: $activeImportSheet, onDismiss: {
            if let pending = deferredCertificateImport {
                // Password was submitted — start the real import only now that
                // the password sheet is fully gone, so the progress sheet
                // presents cleanly instead of being dropped by iOS.
                deferredCertificateImport = nil
                fileImporter.importCertificate(fromLocalURL: pending.url, password: pending.password)
            } else if fileImporter.pendingCertificateURL != nil {
                // Password sheet was swiped away without submitting.
                fileImporter.cancelPendingCertificateImport()
            } else if fileImporter.currentFileURL != nil {
                // Progress sheet dismissed — reset so the same file can be
                // imported again later.
                fileImporter.currentFileURL = nil
            }
        }) { sheet in
            switch sheet {
            case .progress(let url):
                FileImportProgressView(url: url)
            case .certificatePassword(let url, let fileName):
                P12PasswordEntryView(
                    fileName: fileName.isEmpty ? url.lastPathComponent : fileName,
                    onCancel: { fileImporter.cancelPendingCertificateImport() },
                    onImport: { password in
                        // Clear the published pending URL so the single sheet slot
                        // actually dismisses. The import itself remains deferred
                        // until onDismiss, after the password sheet animation ends.
                        deferredCertificateImport = (url, password)
                        fileImporter.pendingCertificateURL = nil
                    }
                )
            }
        }
        .onChange(of: fileImporter.currentFileURL) { _, url in
            if let url {
                activeImportSheet = .progress(url)
            } else if case .progress = activeImportSheet {
                activeImportSheet = nil
            }
        }
        .onChange(of: fileImporter.pendingCertificateURL) { _, url in
            if let url {
                activeImportSheet = .certificatePassword(
                    url: url,
                    fileName: fileImporter.pendingCertificateFileName
                )
            } else if case .certificatePassword = activeImportSheet {
                activeImportSheet = nil
            }
        }
        .alert("Certificate Import Failed", isPresented: Binding(
            get: { fileImporter.lastImportError != nil && fileImporter.currentFileURL == nil },
            set: { if !$0 { fileImporter.lastImportError = nil } }
        )) {
            Button("OK", role: .cancel) { fileImporter.lastImportError = nil }
        } message: {
            Text(fileImporter.lastImportError ?? "Unknown certificate import error.")
        }
    }
}

private extension View {
    func tabVisibility(_ visible: Bool) -> some View {
        opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
    }
}
