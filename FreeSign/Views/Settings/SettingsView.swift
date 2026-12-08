import SwiftUI
import PhotosUI

struct SettingsView: View {
    @StateObject private var dataManager = AppDataManager.shared
    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var diagnostics = ImportDiagnostics.shared
    @State private var showCleanupAlert = false
    @State private var showResetAlert = false
    @State private var shareURL: URL?
    @State private var photoPickerItem: PhotosPickerItem?
    
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // Header
                headerSection
                
                // Theme Settings
                themeSettingsSection
                
                // Appearance Settings
                appearanceSettingsSection
                
                // App Settings
                appSettingsSection
                
                // Device Info
                deviceInfoSection
                
                // Advanced Settings
                advancedSettingsSection
                
                // Certificates
                certificatesSection
                
                // Quick Links
                quickLinksSection
                
                // About
                aboutSection
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollContentBackground(.hidden)
        .background(ThemeManager.shared.backgroundView.allowsHitTesting(false))
        // `.interactively` installs a keyboard-tracking pan gesture on the scroll
        // view that competes with taps on rows — controls needed repeated presses.
        // `.immediately` still dismisses the keyboard on scroll, without the gesture.
        .scrollDismissesKeyboard(.immediately)
        // NOTE: no container-level tap gesture here. An ".onTapGesture { }"
        // (or .contentShape + empty tap) on the ScrollView sits above every
        // row and swallows the first tap of a two-tap recognizer, so rows
        // only respond intermittently. Rows already hit-test correctly on
        // their own via their button/toggle/picker content shapes.
        .appNavigationTitle("Settings")
        .appNavigationStyle()
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    hideKeyboard()
                }
                .font(AppFont.body.bold())
                .foregroundColor(theme.accentColor)
            }
            ToolbarItem(placement: .primaryAction) {
                TabAssistantButton(
                    sourceView: "Settings",
                    summary: settingsAssistantSummary,
                    details: settingsAssistantDetails
                )
            }
        }
        // One alert slot, switched by which confirmation was requested. Two stacked
        // .alert modifiers on the same view mean only the last one ever presents —
        // which left "Clean Temporary Files?" dead no matter how many times it was tapped.
        .alert(
            showCleanupAlert ? "Clean Temporary Files?" : "Reset All Settings?",
            isPresented: Binding(
                get: { showCleanupAlert || showResetAlert },
                set: { presenting in
                    if !presenting {
                        showCleanupAlert = false
                        showResetAlert = false
                    }
                }
            )
        ) {
            if showCleanupAlert {
                Button("Cancel", role: .cancel) {}
                Button("Clean", role: .destructive) {
                    cleanupTemporaryFiles()
                }
            } else {
                Button("Cancel", role: .cancel) {}
                Button("Reset and Erase AI Data", role: .destructive) {
                    resetAllSettings()
                }
            }
        } message: {
            Text(showCleanupAlert
                 ? "This will remove all temporary extraction files. This action cannot be undone."
                 : "This restores FreeSign preferences and permanently removes AI provider configurations, API keys, and saved assistant conversations. Imported IPAs and certificates are not deleted.")
        }
        .sheet(isPresented: Binding(
            get: { shareURL != nil },
            set: { if !$0 { shareURL = nil } }
        )) {
            if let shareURL {
                ActivityShareSheet(items: [shareURL])
            }
        }
        // Picking a background photo straight from Settings.
        .alert("Background Image", isPresented: Binding(
            get: { theme.photoSaveError != nil },
            set: { if !$0 { theme.photoSaveError = nil } }
        )) {
            Button("OK", role: .cancel) { theme.photoSaveError = nil }
        } message: {
            Text(theme.photoSaveError ?? "")
        }
        .onChange(of: photoPickerItem) { _, item in
            guard let item else { return }
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else { return }
                await MainActor.run { theme.setPhoto(image) }
            }
            photoPickerItem = nil
        }
    }
    
    // MARK: - Assistant
    
    private var settingsAssistantSummary: String {
        let certs = dataManager.certificates.count
        let imported = dataManager.importedApps.count
        let installed = dataManager.installedApps.count
        return "Settings tab: \(certs) certificate(s), \(imported) imported app(s), "
             + "\(installed) signed app(s). Theme: \(theme.preset.displayName)."
    }

    private var settingsAssistantDetails: [String: Any] {
        [
            "theme": theme.preset.displayName,
            "cardStyle": theme.cardStyle.displayName,
            "backgroundPhotoEnabled": theme.hasPhoto,
            "appIconStyle": theme.appIconStyle.displayName,
            "showAppIcons": theme.showAppIcons,
            "smoothAnimations": settings.showAnimations,
            "autoImportFromRepos": settings.autoImportFromRepos,
            "confirmDeletions": settings.confirmDeletions,
            "showTips": settings.showTips,
            "developerMode": settings.developerMode,
            "assistantProviderActive": AISettings.shared.hasActiveProvider
        ]
    }
    
    // MARK: - Header
    
    private var headerSection: some View {
        HStack(spacing: 12) {
            Image(systemName: "gearshape")
                .font(.title2)
                .foregroundStyle(theme.accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("FreeSign").font(AppFont.headline)
                Text("Appearance, signing, and assistant")
                    .font(AppFont.caption)
                    .foregroundStyle(AppColors.secondaryText)
            }
            Spacer()
        }
        .padding(.top, 8)
    }

    // MARK: - Theme Settings
    
    private var themeSettingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Theme")
                    .font(AppFont.title)
                    .foregroundColor(AppColors.primaryText)
                
                Spacer()
                
                NavigationLink(destination: ThemeView()) {
                    Text("See All")
                        .font(AppFont.caption)
                        .foregroundColor(theme.accentColor)
                }
                .buttonStyle(SettingsRowButtonStyle())
                .contentShape(Rectangle())
            }
            .padding(.horizontal, 4)
            
            // Theme preview and quick access
            VStack(spacing: 1) {
                // Current theme preview
                HStack(spacing: 12) {
                    // Theme icon
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(theme.surfaceColor)
                            .frame(width: 44, height: 44)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(AppColors.cardBorder, lineWidth: 1)
                            )
                        
                        if theme.hasPhoto {
                            Image(systemName: "photo")
                                .font(.system(size: 18))
                                .foregroundColor(theme.accentColor)
                        } else {
                            Image(systemName: "paintpalette")
                                .font(.system(size: 18))
                                .foregroundColor(theme.accentColor)
                        }
                    }
                    
                    // Theme info
                    VStack(alignment: .leading, spacing: 1) {
                        Text(theme.preset.displayName)
                            .font(AppFont.body)
                            .foregroundColor(AppColors.primaryText)
                        
                        if theme.hasPhoto {
                            Text("Photo Background")
                                .font(AppFont.small)
                                .foregroundColor(AppColors.secondaryText)
                        } else {
                            Text("Color Theme")
                                .font(AppFont.small)
                                .foregroundColor(AppColors.secondaryText)
                        }
                    }
                    
                    Spacer()
                    
                    // Theme actions
                    HStack(spacing: 8) {
                        // Opens the system photo picker directly. Previously this only
                        // flipped `hasPhoto` without ever setting a photo, which cleared
                        // the app background and made the feature look broken.
                        PhotosPicker(
                            selection: $photoPickerItem,
                            matching: .images,
                            photoLibrary: .shared()
                        ) {
                            Image(systemName: theme.photo == nil ? "photo.badge.plus" : "photo")
                                .font(.system(size: 14))
                                .foregroundColor(theme.accentColor)
                                .padding(8)
                        }
                        .buttonStyle(SettingsRowButtonStyle())
                        .contentShape(Rectangle())
                        
                        NavigationLink(destination: ThemeView()) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(AppColors.disabledText)
                        }
                        .buttonStyle(SettingsRowButtonStyle())
                        .contentShape(Rectangle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                
                Divider()
                    .background(AppColors.cardBorder)
                    .padding(.leading, 16)
                
                // Quick theme presets
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ThemePreset.allCases.filter { $0 != .custom }, id: \.self) { preset in
                            Button {
                                theme.preset = preset
                            } label: {
                                VStack(spacing: 4) {
                                    Circle()
                                        .fill(Color(hex: preset.accentHex))
                                        .frame(width: 32, height: 32)
                                        .overlay(
                                            Circle()
                                                .stroke(Color(hex: preset.accentHex).opacity(0.3), lineWidth: 2)
                                        )
                                    
                                    Text(preset.displayName)
                                        .font(AppFont.small)
                                        .foregroundColor(AppColors.secondaryText)
                                        .frame(width: 60)
                                        .lineLimit(1)
                                }
                                .padding(.vertical, 4)
                                .background(theme.preset == preset ? theme.accentColor.opacity(0.1) : .clear)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(theme.preset == preset ? theme.accentColor : .clear, lineWidth: 1)
                                )
                            }
                            .buttonStyle(SettingsRowButtonStyle())
                            .contentShape(Rectangle())
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                }
            }
            .background(ThemeManager.shared.surfaceColor)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(AppColors.cardBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            )
        }
    }
    
    // MARK: - Appearance Settings
    
    private var appearanceSettingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Appearance")
                .font(AppFont.title)
                .foregroundColor(AppColors.primaryText)
                .padding(.horizontal, 4)
            
            VStack(spacing: 1) {
                // Card Style
                ToggleRow(
                    icon: "rectangle.stack",
                    title: "Glass Card Style",
                    subtitle: theme.cardStyle == .glass ? "Enabled" : "Disabled",
                    isOn: Binding(
                        get: { theme.cardStyle == .glass },
                        set: { isGlass in
                            theme.cardStyle = isGlass ? .glass : .outlined
                        }
                    )
                )
                
                Divider()
                    .background(AppColors.cardBorder)
                    .padding(.leading, 16)
                
                // Animations
                ToggleRow(
                    icon: "sparkles",
                    title: "Smooth Animations",
                    subtitle: "Enable fluid transitions",
                    isOn: Binding(
                        get: { settings.showAnimations },
                        set: {
                            settings.showAnimations = $0
                            settings.save()
                        }
                    )
                )
                
                Divider()
                    .background(AppColors.cardBorder)
                    .padding(.leading, 16)
                
                // App Icon Style (Feather feature)
                PickerRow(
                    icon: "app.fill",
                    title: "App Icon Style",
                    selection: Binding(
                        get: { theme.appIconStyle },
                        set: { theme.appIconStyle = $0 }
                    ),
                    options: [
                        PickerOption(title: "System", value: AppIconStyle.system),
                        PickerOption(title: "Rounded", value: AppIconStyle.rounded),
                        PickerOption(title: "Squared", value: AppIconStyle.squared)
                    ]
                )
                
                Divider()
                    .background(AppColors.cardBorder)
                    .padding(.leading, 16)
                
                // Show App Icons
                ToggleRow(
                    icon: "app.fill",
                    title: "Show App Icons",
                    subtitle: "Display app icons in lists",
                    isOn: Binding(
                        get: { theme.showAppIcons },
                        set: { theme.showAppIcons = $0 }
                    )
                )
            }
            .background(ThemeManager.shared.surfaceColor)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(AppColors.cardBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            )
        }
    }
    
    // MARK: - App Settings
    
    private var appSettingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("App Settings")
                .font(AppFont.title)
                .foregroundColor(AppColors.primaryText)
                .padding(.horizontal, 4)
            
            VStack(spacing: 1) {
                // Auto Import
                ToggleRow(
                    icon: "tray.and.arrow.down",
                    title: "Auto Import from Repos",
                    subtitle: "Automatically import apps from repositories",
                    isOn: Binding(
                        get: { settings.autoImportFromRepos },
                        set: {
                            settings.autoImportFromRepos = $0
                            settings.save()
                        }
                    )
                )
                
                Divider()
                    .background(AppColors.cardBorder)
                    .padding(.leading, 16)
                
                // Confirm Deletions
                ToggleRow(
                    icon: "trash",
                    title: "Confirm Deletions",
                    subtitle: "Ask before deleting apps or certificates",
                    isOn: Binding(
                        get: { settings.confirmDeletions },
                        set: {
                            settings.confirmDeletions = $0
                            settings.save()
                        }
                    )
                )
                
                Divider()
                    .background(AppColors.cardBorder)
                    .padding(.leading, 16)
                
                // Show Tips
                ToggleRow(
                    icon: "lightbulb",
                    title: "Show Tips",
                    subtitle: "Display helpful tips and hints",
                    isOn: Binding(
                        get: { settings.showTips },
                        set: {
                            settings.showTips = $0
                            settings.save()
                        }
                    )
                )
            }
            .background(ThemeManager.shared.surfaceColor)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(AppColors.cardBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            )
        }
    }
    
    // MARK: - Device Info
    
    private var deviceInfoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Device Info")
                .font(AppFont.title)
                .foregroundColor(AppColors.primaryText)
                .padding(.horizontal, 4)
            
            VStack(spacing: 1) {
                AboutRow(title: "Device Name", value: UIDevice.current.name)
                AboutRow(title: "System Version", value: UIDevice.current.systemVersion)
                AboutRow(title: "Model", value: UIDevice.current.model)
                AboutRow(title: "Identifier", value: UIDevice.current.identifierForVendor?.uuidString ?? "Unknown")
            }
            .background(ThemeManager.shared.surfaceColor)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(AppColors.cardBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            )
        }
    }
    
    // MARK: - Advanced Settings
    
    private var advancedSettingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Advanced")
                    .font(AppFont.title)
                    .foregroundColor(AppColors.primaryText)
                
                Spacer()
                
                // Developer mode toggle
                Button {
                    settings.developerMode.toggle()
                    settings.save()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: settings.developerMode ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 12))
                            .foregroundColor(settings.developerMode ? AppColors.success : AppColors.disabledText)
                        
                        Text("Developer Mode")
                            .font(AppFont.caption)
                            .foregroundColor(settings.developerMode ? AppColors.success : AppColors.disabledText)
                    }
                }
                .buttonStyle(SettingsRowButtonStyle())
                .contentShape(Rectangle())
                .padding(.vertical, 8)
            }
            .padding(.horizontal, 4)
            
            VStack(spacing: 1) {
                // Diagnostics — the import trail. Always available (not gated on
                // Developer Mode) because a failed certificate import is a
                // normal user situation that needs evidence.
                NavigationLink {
                    DiagnosticsView()
                } label: {
                    SettingsRow(
                        icon: "stethoscope",
                        title: "Import Diagnostics",
                        subtitle: diagnosticsSubtitle,
                        color: AppColors.info
                    )
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .accessibilityIdentifier("settings.importDiagnostics")

                Divider()
                    .background(AppColors.cardBorder)
                    .padding(.leading, 16)

                // Maintenance
                Button(action: {
                    showCleanupAlert = true
                }) {
                    SettingsRow(
                        icon: "trash",
                        title: "Clean Temporary Files",
                        subtitle: "Remove leftover extraction files",
                        color: AppColors.warning
                    )
                }
                .buttonStyle(SettingsRowButtonStyle())
                .contentShape(Rectangle())

                Divider()
                    .background(AppColors.cardBorder)
                    .padding(.leading, 16)

                if settings.developerMode {
                    // Debug options
                    Button(action: {
                        exportDebugInfo()
                    }) {
                        SettingsRow(
                            icon: "doc.text",
                            title: "Export Debug Info",
                            subtitle: "Share an app-state report for debugging",
                            color: AppColors.info
                        )
                    }
                    .buttonStyle(SettingsRowButtonStyle())
                    .contentShape(Rectangle())

                    Divider()
                        .background(AppColors.cardBorder)
                        .padding(.leading, 16)
                }

                Button(action: {
                    showResetAlert = true
                }) {
                    SettingsRow(
                        icon: "arrow.clockwise",
                        title: "Reset All Settings",
                        subtitle: "Restore default preferences",
                        color: AppColors.destructive
                    )
                }
                .buttonStyle(SettingsRowButtonStyle())
                .contentShape(Rectangle())
            }
            .background(ThemeManager.shared.surfaceColor)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(AppColors.cardBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            )
        }
    }
    
    /// Surfaces the recorded failure count right on the Settings row, so the
    /// diagnostics screen is discoverable when something has gone wrong.
    private var diagnosticsSubtitle: String {
        let failures = ImportDiagnostics.shared.failureCount
        if failures > 0 {
            return "\(failures) recorded import failure(s) — tap to review"
        }
        return "Review the import log on this device"
    }

    // MARK: - Certificates
    
    private var certificatesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Certificates")
                .font(AppFont.title)
                .foregroundColor(AppColors.primaryText)
                .padding(.horizontal, 4)
            
            VStack(spacing: 1) {
                NavigationLink {
                    CertificatesView(embeddedInSettings: true)
                } label: {
                    SettingsRow(
                        icon: "checkmark.shield",
                        title: "Manage Certificates",
                        subtitle: "\(dataManager.certificates.count) certificate(s) imported",
                        color: theme.accentColor
                    )
                }
                .buttonStyle(SettingsRowButtonStyle())
                .accessibilityIdentifier("settings.manageCertificates")

                Divider()
                    .background(AppColors.cardBorder)
                    .padding(.leading, 16)

                Button(action: { installUUIDProfile() }) {
                    SettingsRow(
                        icon: "cpu",
                        title: "Install UUID Profile",
                        subtitle: "Extract device UUID for signing",
                        color: AppColors.info
                    )
                }
                .buttonStyle(SettingsRowButtonStyle())
                .contentShape(Rectangle())
            }
            .background(ThemeManager.shared.surfaceColor)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(AppColors.cardBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            )
        }
    }
    
    // MARK: - Quick Links
    
    private var quickLinksSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Quick Links")
                .font(AppFont.title)
                .foregroundColor(AppColors.primaryText)
                .padding(.horizontal, 4)
            
            VStack(spacing: 1) {
                NavigationLink(destination: SourcesView()) {
                    SettingsRow(
                        icon: "tray.and.arrow.down",
                        title: "Manage Sources",
                        subtitle: "Configure IPA repositories",
                        color: theme.accentColor
                    )
                }
                .buttonStyle(SettingsRowButtonStyle())
                .contentShape(Rectangle())

                Divider()
                    .background(AppColors.cardBorder)
                    .padding(.leading, 16)

                NavigationLink(destination: AppsView()) {
                    SettingsRow(
                        icon: "square.grid.2x2",
                        title: "Browse All Apps",
                        subtitle: "\(allSourceAppCount) app(s) across all repositories",
                        color: theme.accentColor
                    )
                }
                .buttonStyle(SettingsRowButtonStyle())
                .contentShape(Rectangle())

                Divider()
                    .background(AppColors.cardBorder)
                    .padding(.leading, 16)

                NavigationLink(destination: AssistantSettingsView()) {
                    SettingsRow(
                        icon: "brain",
                        title: "Lab Assistant",
                        subtitle: "AI providers and settings",
                        color: AppColors.info
                    )
                }
                .buttonStyle(SettingsRowButtonStyle())
                .contentShape(Rectangle())
                .accessibilityIdentifier("settings.labAssistant")

                Divider()
                    .background(AppColors.cardBorder)
                    .padding(.leading, 16)

                NavigationLink(destination: LibraryView()) {
                    SettingsRow(
                        icon: "square.on.square",
                        title: "Imported Apps",
                        subtitle: "\(dataManager.importedApps.count) app(s)",
                        color: AppColors.secondaryText
                    )
                }
                .buttonStyle(SettingsRowButtonStyle())
                .contentShape(Rectangle())
            }
            .background(ThemeManager.shared.surfaceColor)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(AppColors.cardBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            )
        }
    }
    
    // MARK: - About
    
    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("About")
                .font(AppFont.title)
                .foregroundColor(AppColors.primaryText)
                .padding(.horizontal, 4)
            
            VStack(spacing: 1) {
                AboutRow(title: "Version", value: appVersion)
                AboutRow(title: "Build", value: buildNumber)
                AboutRow(title: "Zsign Engine", value: "v1.2")
                
                Divider()
                    .background(AppColors.cardBorder)
                    .padding(.leading, 16)
                
                Text("Inspired by:")
                    .font(AppFont.caption)
                    .foregroundColor(AppColors.disabledText)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                
                LinkRow(title: "Feather (UI Reference)", url: "https://github.com/claration/Feather")
                LinkRow(title: "Zsign (Signing Engine)", url: "https://github.com/zhlynn/zsign")
                LinkRow(title: "eSign+ (Feature Reference)", url: "https://github.com/eSignPlus/eSignPlus")
                
                Divider()
                    .background(AppColors.cardBorder)
                    .padding(.leading, 16)
                
                Text("Created by Michael Shingara")
                    .font(AppFont.caption)
                    .foregroundColor(AppColors.disabledText)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
            }
            .background(ThemeManager.shared.surfaceColor)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(AppColors.cardBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            )
        }
    }
    
    // MARK: - Helper Methods
    
    private var allSourceAppCount: Int {
        var seen = Set<String>()
        var count = 0
        for source in dataManager.sources {
            for app in source.apps {
                let key = app.bundleID.isEmpty ? app.id.uuidString : app.bundleID
                if seen.insert(key).inserted {
                    count += 1
                }
            }
        }
        return count
    }
    
    private var appVersion: String {
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }
    
    private var buildNumber: String {
        return Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }
    
    private func cleanupTemporaryFiles() {
        StorageManager.shared.cleanupAllExtracts()
        print("Temporary files cleaned up")
    }
    
    private func exportDebugInfo() {
        let report = """
        FreeSign Debug Report
        =====================
        Generated: \(Date())
        App version: \(appVersion) (build \(buildNumber))
        Device: \(UIDevice.current.model) — iOS \(UIDevice.current.systemVersion) (\(UIDevice.current.name))

        Library
        - Imported (unsigned) apps: \(dataManager.importedApps.count)
        - Signed apps: \(dataManager.installedApps.count)

        Sources
        - Repositories: \(dataManager.sources.count)
        - Apps across repositories: \(allSourceAppCount)

        Files
        - Items in workspace: \(dataManager.files.count)

        Certificates
        - Total: \(dataManager.certificates.count)
        - Expired: \(dataManager.certificates.filter { $0.isExpired }.count)

        Lab Assistant
        - Providers configured: \(AISettings.shared.providerConfigs.count)
        - Active provider: \(AISettings.shared.activeProvider?.name ?? "none")
        - Context sharing: \(AISettings.shared.sendContextByDefault ? "on" : "off")

        Appearance
        - Theme: \(theme.preset.displayName)
        - Card style: \(theme.cardStyle.displayName)
        - App icon style: \(theme.appIconStyle.displayName)
        - Photo background: \(theme.hasPhoto ? "on" : "off")

        Behavior
        - Default tab: \(settings.defaultTab.rawValue)
        - Show animations: \(settings.showAnimations)
        - Auto-import from repositories: \(settings.autoImportFromRepos)
        - Confirm deletions: \(settings.confirmDeletions)
        - Developer mode: \(settings.developerMode)
        """
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("FreeSign-Debug-Report.txt")
        do {
            try report.data(using: .utf8)?.write(to: url, options: .atomic)
            shareURL = url
        } catch {
            print("Debug info export failed: \(error.localizedDescription)")
        }
    }
    
    private func resetAllSettings() {
        // Reset theme settings
        theme.preset = .bronzeVault
        theme.cardStyle = .outlined
        theme.hasPhoto = false
        theme.removePhoto()
        theme.appIconStyle = .system
        theme.signingBehavior = .ask
        theme.certificateValidation = .strict
        theme.repositoryBehavior = .manualRefresh
        theme.appSorting = .name
        theme.showAppIcons = true
        
        // Reset app settings
        settings.resetToDefaults()
        Task {
            _ = await AISettings.shared.eraseAllData()
        }
        
        print("All settings reset to defaults")
    }
    
    private func installUUIDProfile() {
        let profileXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>PayloadUUID</key>
            <string>\(UUID().uuidString.uppercased())</string>
            <key>PayloadType</key>
            <string>Configuration</string>
            <key>PayloadOrganization</key>
            <string>FreeSign</string>
            <key>PayloadIdentifier</key>
            <string>com.freesign.uuid-profile</string>
            <key>PayloadDisplayName</key>
            <string>FreeSign UUID</string>
            <key>PayloadDescription</key>
            <string>Extracts device UUID for FreeSign</string>
            <key>PayloadVersion</key>
            <integer>1</integer>
            <key>PayloadContent</key>
            <array>
                <dict>
                    <key>PayloadUUID</key>
                    <string>\(UUID().uuidString.uppercased())</string>
                    <key>PayloadType</key>
                    <string>com.apple.mdm</string>
                    <key>PayloadIdentifier</key>
                    <string>com.freesign.uuid-payload</string>
                    <key>PayloadDisplayName</key>
                    <string>UUID Extraction</string>
                    <key>PayloadDescription</key>
                    <string>Requests device UUID</string>
                    <key>PayloadVersion</key>
                    <integer>1</integer>
                    <key>UDID</key>
                    <true/>
                </dict>
            </array>
        </dict>
        </plist>
        """
        
        let data = profileXML.data(using: .utf8)!
        // Hand the .mobileconfig to the user via the share sheet: iOS only
        // installs configuration profiles from Safari/Mail, so this is the
        // reliable route (write file → user opens it from Files/Safari).
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("FreeSign-UUID.mobileconfig")
        do {
            try data.write(to: url, options: .atomic)
            shareURL = url
        } catch {
            print("Failed to prepare UUID profile: \(error.localizedDescription)")
        }
    }
}

// MARK: - Settings Row

/// Press-responsive style for Settings rows. `PlainButtonStyle` gives no visual
/// acknowledgment on touch, which makes rows feel unresponsive; dimming the row
/// while pressed confirms every tap.
///
/// Note: this deliberately avoids `.scaleEffect`. On iOS 26+ SwiftUI's hit-testing
/// inside ScrollViews does not account for transforms, so scaling the label during
/// a press can detach the touch area from the visible row — exactly the
/// "options don't respond to touch" symptom. Opacity-only feedback is stable.
struct SettingsRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

struct SettingsRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let color: Color
    
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundColor(color)
                .frame(width: 24)
            
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(AppFont.body)
                    .foregroundColor(AppColors.primaryText)
                Text(subtitle)
                    .font(AppFont.small)
                    .foregroundColor(AppColors.secondaryText)
            }
            
            Spacer()
            
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(AppColors.disabledText)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }
}

// MARK: - About Row

struct AboutRow: View {
    let title: String
    let value: String
    
    var body: some View {
        HStack {
            Text(title)
                .font(AppFont.body)
                .foregroundColor(AppColors.primaryText)
            Spacer()
            Text(value)
                .font(AppFont.body)
                .foregroundColor(AppColors.secondaryText)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

// MARK: - Link Row

struct LinkRow: View {
    let title: String
    let url: String
    
    var body: some View {
        Link(destination: URL(string: url)!) {
            HStack {
                Text(title)
                    .font(AppFont.body)
                    .foregroundColor(ThemeManager.shared.accentColor)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(ThemeManager.shared.accentColor)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }
}

// MARK: - Stat Card

struct StatCard: View {
    let icon: String
    let value: String
    let label: String
    let color: Color
    
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundColor(color)
            
            Text(value)
                .font(AppFont.largeTitle)
                .foregroundColor(AppColors.primaryText)
            
            Text(label)
                .font(AppFont.small)
                .foregroundColor(AppColors.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(ThemeManager.shared.surfaceColor)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(AppColors.cardBorder, lineWidth: 1)
                .allowsHitTesting(false)
        )
    }
}
