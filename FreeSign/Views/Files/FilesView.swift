import SwiftUI
import UIKit
import UniformTypeIdentifiers
import QuickLook
import Combine

// MARK: - FilesView

struct FilesView: View {
    var isActive = true
    @StateObject private var viewModel = FilesViewModel()
    @ObservedObject private var theme = ThemeManager.shared
    @State private var plistFileURL: URL?
    @State private var hexEditorFileURL: URL?
    @State private var textEditorFileURL: URL?
    @State private var quickLookFileURL: URL?
    @State private var localModelInfoFileURL: URL?
    @State private var moveFileItem: FileItem?
    @State private var navigateToDirectory: URL?
    @State private var showExtractProgress = false
    @State private var extractProgress = 0.0
    @State private var extractFileName = ""
    @State private var showNewFolderDialog = false
    @State private var showNewTextFileDialog = false
    @State private var newFolderName = ""
    @State private var newTextFileName = "Untitled.txt"
    
    var body: some View {
        NavigationStack {
            mainContent
                .navigationTitle(viewModel.currentDirectory.lastPathComponent == "Documents" ? "Files" : viewModel.currentDirectory.lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .searchable(text: $viewModel.searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search files...")
                .toolbar { toolbarContent }
                .onAppear { viewModel.loadFiles() }
                .onChange(of: isActive) { _, active in
                    if active { viewModel.loadFiles() }
                }
                .modifier(fileModifiers)

        }
    }
    
    // MARK: - Main Content
    
    private var mainContent: some View {
        ZStack {
            theme.backgroundView.allowsHitTesting(false)

            VStack(spacing: 0) {
                // File List
                filesContentView
            }
        }
    }
    
    // MARK: - File Modifiers
    
    private var fileModifiers: some ViewModifier {
        FilesViewModifiers(
            viewModel: viewModel,
            plistFileURL: $plistFileURL,
            hexEditorFileURL: $hexEditorFileURL,
            textEditorFileURL: $textEditorFileURL,
            quickLookFileURL: $quickLookFileURL,
            localModelInfoFileURL: $localModelInfoFileURL,
            navigateToDirectory: $navigateToDirectory,
            showExtractProgress: $showExtractProgress,
            extractProgress: $extractProgress,
            extractFileName: $extractFileName,
            showNewFolderDialog: $showNewFolderDialog,
            showNewTextFileDialog: $showNewTextFileDialog,
            newFolderName: $newFolderName,
            newTextFileName: $newTextFileName,
            onFilePickerResult: handleFilePickerResult,
            onMoveResult: handleMoveResult,
            onNavigate: { url in
                navigateToDirectory = nil
                viewModel.currentDirectory = url
                viewModel.loadFiles()
            }
        )
    }
    
    // MARK: - Toolbar Content
    
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) {
            // Sort menu
            Menu {
                ForEach(FilesViewModel.SortOption.allCases) { option in
                    Button {
                        if viewModel.sortOption == option {
                            viewModel.updateSort(option: option, ascending: !viewModel.sortAscending)
                        } else {
                            viewModel.updateSort(option: option, ascending: true)
                        }
                    } label: {
                        HStack {
                            Image(systemName: option.systemImage)
                            Text(option.displayName)
                            if viewModel.sortOption == option {
                                Image(systemName: viewModel.sortAscending ? "chevron.up" : "chevron.down")
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(theme.accentColor)
            }
        }
        
        ToolbarItem(placement: .navigationBarTrailing) {
            // Add button
            Menu {
                Button {
                    viewModel.showingImporter = true
                } label: {
                    Label("Import Files", systemImage: "doc.badge.plus")
                }
                
                Button {
                    showNewFolderDialog = true
                } label: {
                    Label("New Folder", systemImage: "folder.badge.plus")
                }
                
                Button {
                    showNewTextFileDialog = true
                } label: {
                    Label("New Text File", systemImage: "doc.badge.plus")
                }
                
                Menu("Filter", systemImage: "line.3.horizontal.decrease") {
                    Picker("File Type", selection: $viewModel.filterCategory) {
                        ForEach(FileCategory.allCases) { category in
                            Text(category.rawValue).tag(category)
                        }
                    }
                }

                Divider()

                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) {
                        viewModel.isEditMode = viewModel.isEditMode == .active ? .inactive : .active
                        if viewModel.isEditMode == .inactive {
                            viewModel.selectedItems.removeAll()
                        }
                    }
                } label: {
                    Label(
                        viewModel.isEditMode == .active ? "Done" : "Select",
                        systemImage: viewModel.isEditMode == .active ? "checkmark.circle" : "checkmark.circle.badge.questionmark"
                    )
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(theme.accentColor)
            }
            .accessibilityLabel("File Options")
            .menuStyle(BorderlessButtonMenuStyle())
            .menuIndicator(.hidden)
        }

        ToolbarItem(placement: .navigationBarTrailing) {
            TabAssistantButton(
                sourceView: "Files",
                summary: filesAssistantSummary,
                details: filesAssistantDetails
            )
        }
        
        // Edit mode toolbar
        if viewModel.isEditMode == .active {
            ToolbarItem(placement: .bottomBar) {
                HStack(spacing: 16) {
                    // Select All
                    Button {
                        viewModel.selectAll()
                    } label: {
                        Label(
                            viewModel.isAllSelected ? "Deselect All" : "Select All",
                            systemImage: viewModel.isAllSelected ? "checklist.unchecked" : "checklist.checked"
                        )
                    }
                    .disabled(viewModel.filteredFiles.isEmpty)
                    
                    // Move
                    Button {
                        viewModel.showDirectoryPicker = true
                    } label: {
                        Label("Move", systemImage: "folder")
                    }
                    .disabled(viewModel.selectedItems.isEmpty)
                    
                    // Share
                    Button {
                        shareSelectedFiles()
                    } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .disabled(viewModel.selectedItems.isEmpty)
                    
                    // Delete
                    Button(role: .destructive) {
                        viewModel.deleteSelectedItems()
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .disabled(viewModel.selectedItems.isEmpty)
                }
                .foregroundColor(theme.accentColor)
            }
        }
    }

    // MARK: - Assistant

    /// Summary of what is currently on the Files tab, for the Lab Assistant.
    private var filesAssistantSummary: String {
        let total = viewModel.files.count
        let models = viewModel.files.filter { $0.isLocalModelFile }.count
        let ipas = viewModel.files.filter { $0.isIPA }.count
        let folder = viewModel.currentDirectory.lastPathComponent
        return "Files tab: viewing \"\(folder)\" with \(total) item(s) "
             + "(\(models) model file(s), \(ipas) IPA(s))."
    }

    private var filesAssistantDetails: [String: Any] {
        [
            "currentFolder": viewModel.currentDirectory.lastPathComponent,
            "searchQuery": viewModel.searchText,
            "filter": viewModel.filterCategory.rawValue,
            "sort": "\(viewModel.sortOption.rawValue), \(viewModel.sortAscending ? "ascending" : "descending")",
            "visibleFiles": viewModel.filteredFiles.prefix(30).map { file in
                "\(file.name) [\(file.fileTypeDisplayName), \(file.formattedSize)]"
            }
        ]
    }
    
    // MARK: - Files Content View
    
    @ViewBuilder
    private var filesContentView: some View {
        if viewModel.filteredFiles.isEmpty {
            FileUIHelpers.emptyStateView(for: viewModel.filterCategory) {
                viewModel.showingImporter = true
            }
        } else {
            List {
                ForEach(viewModel.filteredFiles) { file in
                    FileRow(
                        file: file,
                        isSelected: viewModel.selectedItems.contains(file),
                        viewModel: viewModel,
                        plistFileURL: $plistFileURL,
                        hexEditorFileURL: $hexEditorFileURL,
                        textEditorFileURL: $textEditorFileURL,
                        quickLookFileURL: $quickLookFileURL,
                        localModelInfoFileURL: $localModelInfoFileURL,
                        moveFileItem: $moveFileItem,
                        navigateToDirectory: $navigateToDirectory,
                        showExtractProgress: $showExtractProgress,
                        extractProgress: $extractProgress,
                        extractFileName: $extractFileName,
                        onExtractArchive: { file in
                            extractArchive(file)
                        },
                        onPackageApp: { file in
                            packageAppAsIPA(file)
                        },
                        onImportIPA: { file in
                            importIPAToLibrary(file)
                        },
                        onImportCertificate: { file in
                            importCertificate(file)
                        },
                        onImportProvisioningProfile: { file in
                            importProvisioningProfile(file)
                        },
                        onOpenInEditor: { file in
                            // Open in appropriate editor
                            if file.isPlistFile || file.isEntitlementsFile {
                                plistFileURL = file.url
                            } else if file.isTextFile || file.isCodeFile {
                                textEditorFileURL = file.url
                            } else if file.isLocalModelFile {
                                // Model weights are opaque binaries — show info
                                // instead of a failed Quick Look preview.
                                localModelInfoFileURL = file.url
                            } else {
                                quickLookFileURL = file.url
                            }
                        }
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.visible)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.editMode, $viewModel.isEditMode)
        }
    }
    
    // MARK: - Swipe Actions
    
    @ViewBuilder
    private func swipeActions(for file: FileItem) -> some View {
        Button(role: .destructive) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                viewModel.deleteFile(file)
            }
        } label: {
            Label("Delete", systemImage: "trash")
        }
        
        Button {
            UIAlertController.showAlertWithTextBox(
                title: "Rename",
                message: "Enter a new name",
                textFieldPlaceholder: "File name",
                textFieldText: file.name,
                submit: "Rename",
                cancel: "Cancel",
                onSubmit: { name in
                    viewModel.renameFile(newName: name, item: file)
                }
            )
        } label: {
            Label("Rename", systemImage: "pencil")
        }
        .tint(.blue)
    }
    
    // MARK: - File Picker Handling
    
    private func handleFilePickerResult(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            let code = (error as NSError).code
            if code != NSUserCancelledError && code != -1 {
                print("File import failed: \(error.localizedDescription)")
            }
            
        case .success(let urls):
            viewModel.importFiles(urls: urls)
        }
    }
    
    private func handleMoveResult(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            viewModel.moveSelectedItems(to: url)
        case .failure(let error):
            let code = (error as NSError).code
            if code != NSUserCancelledError && code != -1 {
                print("Move failed: \(error.localizedDescription)")
            }
        }
    }
    
    // MARK: - Archive Operations
    
    private func extractArchive(_ file: FileItem) {
        extractFileName = file.name
        showExtractProgress = true
        extractProgress = 0.0
        
        viewModel.extractArchive(file, progressCallback: { progress in
            DispatchQueue.main.async {
                self.extractProgress = progress
            }
        }) { result in
            DispatchQueue.main.async {
                self.showExtractProgress = false
                self.extractProgress = 0.0
                
                switch result {
                case .success(let message):
                    viewModel.loadFiles()
                case .failure(let error):
                    print("Extraction failed: \(error.localizedDescription)")
                }
            }
        }
    }
    
    private func packageAppAsIPA(_ file: FileItem) {
        extractFileName = file.name
        showExtractProgress = true
        extractProgress = 0.0
        
        viewModel.packageAppAsIPA(file, progressCallback: { progress in
            DispatchQueue.main.async {
                self.extractProgress = progress
            }
        }) { result in
            DispatchQueue.main.async {
                self.showExtractProgress = false
                self.extractProgress = 0.0
                
                switch result {
                case .success(let ipaName):
                    viewModel.loadFiles()
                case .failure(let error):
                    print("Packaging failed: \(error.localizedDescription)")
                }
            }
        }
    }
    
    private func importIPAToLibrary(_ file: FileItem) {
        _ = FileImporter.shared.handleFileURL(file.url)
    }

    /// Local P12/PFX files use the same password-first import route as Files.app
    /// sharing, rather than attempting a Quick Look preview of a certificate.
    private func importCertificate(_ file: FileItem) {
        // Certificate files never go to Quick Look; they are copied into the
        // sandbox and then unlocked with a password, exactly like an external
        // "Open with FreeSign" handoff.
        ImportDiagnostics.shared.log("files: certificate row tapped", "name=\(file.name)")
        do {
            try FileImporter.shared.prepareCertificateImport(from: file.url)
        } catch {
            FileImporter.shared.lastImportError = "Failed to prepare \(file.name): \(error.localizedDescription)"
        }
    }

    private func importProvisioningProfile(_ file: FileItem) {
        guard FileImporter.shared.handleFileURL(file.url) else { return }
    }
    
    private func shareSelectedFiles() {
        let urls = Array(viewModel.selectedItems.map { $0.url })
        let activityVC = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        
        if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let rootVC = windowScene.windows.first?.rootViewController {
            rootVC.present(activityVC, animated: true)
        }
    }
}

// MARK: - Files View Modifiers

private struct FilesViewModifiers: ViewModifier {
    @ObservedObject var viewModel: FilesViewModel
    @Binding var plistFileURL: URL?
    @Binding var hexEditorFileURL: URL?
    @Binding var textEditorFileURL: URL?
    @Binding var quickLookFileURL: URL?
    @Binding var localModelInfoFileURL: URL?
    @Binding var navigateToDirectory: URL?
    @Binding var showExtractProgress: Bool
    @Binding var extractProgress: Double
    @Binding var extractFileName: String
    @Binding var showNewFolderDialog: Bool
    @Binding var showNewTextFileDialog: Bool
    @Binding var newFolderName: String
    @Binding var newTextFileName: String
    let onFilePickerResult: (Result<[URL], Error>) -> Void
    let onMoveResult: (Result<URL, Error>) -> Void
    let onNavigate: (URL) -> Void
    
    func body(content: Content) -> some View {
        content
            // The system picker is presented from UIKit (SystemDocumentPicker)
            // instead of SwiftUI's .fileImporter, which was silently dropped
            // when stacked with this view's other presentation modifiers. The
            // trigger stays `viewModel.showingImporter` so every existing call
            // site keeps working.
            .onChange(of: viewModel.showingImporter) { _, isShowing in
                guard isShowing else { return }
                viewModel.showingImporter = false
                SystemDocumentPicker.shared.present(
                    contentTypes: [.item],
                    allowsMultiple: true,
                    caller: "files.import"
                ) { result in
                    onFilePickerResult(result)
                }
            }
            // A single presentation slot for all file viewers. Stacking multiple
            // fullScreenCover modifiers on one view is unsupported by SwiftUI: only
            // one is honored and the others (plus the document picker) can silently
            // fail to present.
            .fullScreenCover(item: filePresentation) { presentation in
                switch presentation {
                case .plist(let url):
                    SimplePlistEditorView(fileURL: url)
                case .hex(let url):
                    HexEditorView(fileURL: url)
                case .text(let url):
                    TextEditorView(fileURL: url)
                case .quickLook(let url):
                    QuickLookPreview(fileURL: url)
                }
            }
            .sheet(isPresented: Binding(
                get: { localModelInfoFileURL != nil },
                set: { if !$0 { localModelInfoFileURL = nil } }
            )) {
                if let url = localModelInfoFileURL {
                    LocalModelInfoView(fileURL: url)
                }
            }
            .overlay {
                if showExtractProgress {
                    ExtractionProgressView(
                        fileName: extractFileName,
                        progress: extractProgress,
                        onCancel: {
                            showExtractProgress = false
                        }
                    )
                }
            }
            .onChange(of: navigateToDirectory) { newURL in
                if let url = newURL {
                    onNavigate(url)
                }
            }
            // One alert slot, switched by which dialog was requested. Two stacked
            // .alert modifiers on the same view cause only the last to ever appear.
            .alert(
                showNewFolderDialog ? "New Folder" : "New Text File",
                isPresented: Binding(
                    get: { showNewFolderDialog || showNewTextFileDialog },
                    set: { presenting in
                        if !presenting {
                            showNewFolderDialog = false
                            showNewTextFileDialog = false
                        }
                    }
                )
            ) {
                if showNewFolderDialog {
                    TextField("Folder name", text: $newFolderName)
                    Button("Create") {
                        viewModel.createNewFolder(name: newFolderName)
                        newFolderName = ""
                    }
                    .disabled(newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Cancel", role: .cancel) { newFolderName = "" }
                } else {
                    TextField("File name", text: $newTextFileName)
                    Button("Create") {
                        viewModel.createNewTextFile(name: newTextFileName)
                        newTextFileName = "Untitled.txt"
                    }
                    .disabled(newTextFileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Cancel", role: .cancel) { newTextFileName = "Untitled.txt" }
                }
            } message: {
                Text(showNewFolderDialog ? "Enter a name for the new folder" : "Enter a name for the new text file")
            }
    }

    // MARK: - Presentation Routing

    /// Which file viewer should be on screen, derived from the individual URL
    /// bindings so the rest of the app keeps setting them independently.
    private enum FilePresentation: Identifiable {
        case plist(URL)
        case hex(URL)
        case text(URL)
        case quickLook(URL)

        var id: String {
            switch self {
            case .plist(let url): return "plist:\(url.absoluteString)"
            case .hex(let url): return "hex:\(url.absoluteString)"
            case .text(let url): return "text:\(url.absoluteString)"
            case .quickLook(let url): return "quickLook:\(url.absoluteString)"
            }
        }
    }

    private var filePresentation: Binding<FilePresentation?> {
        Binding(
            get: {
                if let url = plistFileURL { return .plist(url) }
                if let url = hexEditorFileURL { return .hex(url) }
                if let url = textEditorFileURL { return .text(url) }
                if let url = quickLookFileURL { return .quickLook(url) }
                return nil
            },
            set: { presentation in
                guard presentation == nil else { return }
                plistFileURL = nil
                hexEditorFileURL = nil
                textEditorFileURL = nil
                quickLookFileURL = nil
            }
        )
    }
}

// MARK: - QuickLook Preview

/// QLPreviewController wrapped with its own close button. Embedded directly in
/// a fullScreenCover, QLPreviewController shows no Done control of its own
/// (UIKit only adds one when it presents the controller itself), which trapped
/// the user inside the preview. The overlay button restores an explicit exit.
struct QuickLookPreview: View {
    let fileURL: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        QLPreviewRepresentable(fileURL: fileURL)
            .ignoresSafeArea()
            .overlay(alignment: .topLeading) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 0.5))
                }
                .padding(.leading, 12)
                .padding(.top, 4)
                .accessibilityLabel("Close preview")
            }
    }
}

private struct QLPreviewRepresentable: UIViewControllerRepresentable {
    let fileURL: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(fileURL: fileURL)
    }

    class Coordinator: NSObject, QLPreviewControllerDataSource {
        let fileURL: URL

        init(fileURL: URL) {
            self.fileURL = fileURL
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            return 1
        }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            return fileURL as QLPreviewItem
        }
    }
}
