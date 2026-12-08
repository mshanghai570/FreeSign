import SwiftUI
import QuickLook

// MARK: - FileRow

struct FileRow: View {
    let file: FileItem
    let isSelected: Bool
    @ObservedObject var viewModel: FilesViewModel
    @Binding var plistFileURL: URL?
    @Binding var hexEditorFileURL: URL?
    @Binding var textEditorFileURL: URL?
    @Binding var quickLookFileURL: URL?
    @Binding var localModelInfoFileURL: URL?
    @Binding var moveFileItem: FileItem?
    @Binding var navigateToDirectory: URL?
    @Binding var showExtractProgress: Bool
    @Binding var extractProgress: Double
    @Binding var extractFileName: String
    
    let onExtractArchive: (FileItem) -> Void
    let onPackageApp: (FileItem) -> Void
    let onImportIPA: (FileItem) -> Void
    let onImportCertificate: (FileItem) -> Void
    let onImportProvisioningProfile: (FileItem) -> Void
    let onOpenInEditor: (FileItem) -> Void
    
    @State private var showingActions = false
    @State private var showingShare = false
    @State private var showingRename = false
    @State private var newName = ""

    var body: some View {
        HStack(spacing: 4) {
            Button(action: handleTap) {
                HStack(spacing: 14) {
                    fileIconView
                        .frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(file.name)
                            .font(AppFont.body)
                            .foregroundStyle(AppColors.primaryText)
                            .lineLimit(1)
                        Text(file.isDirectory ? "Folder" : file.formattedSize)
                            .font(AppFont.caption)
                            .foregroundStyle(AppColors.secondaryText)
                    }
                    Spacer(minLength: 4)
                    if viewModel.isEditMode == .active {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(ThemeManager.shared.accentColor)
                    }
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("file.open.\(file.name)")
            .onLongPressGesture {
                guard viewModel.isEditMode == .inactive else { return }
                showingActions = true
            }
            .accessibilityAction(named: "File Actions") { showingActions = true }

            if viewModel.isEditMode == .inactive {
                Button { showingActions = true } label: {
                    Image(systemName: "info.circle")
                        .font(.title3)
                        .foregroundStyle(ThemeManager.shared.accentColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Actions for \(file.name)")
            }
        }
        .confirmationDialog(file.name, isPresented: $showingActions, titleVisibility: .visible) {
            fileActionButtons()
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename", isPresented: $showingRename) {
            TextField("File name", text: $newName)
            Button("Rename") { viewModel.renameFile(newName: newName, item: file) }
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showingShare) {
            ActivityShareSheet(items: [file.url])
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            swipeActionButtons()
        }
    }

    // MARK: - File Icon View
    
    @ViewBuilder
    private var fileIconView: some View {
        if file.isImageFile, let image = UIImage(contentsOfFile: file.url.path) {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(file.fileIconColor.opacity(0.15))
                    .frame(width: 44, height: 44)
                
                Image(systemName: file.fileIcon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(file.fileIconColor)
            }
        }
    }
    
    // MARK: - Tap Handling
    
    private func handleTap() {
        if viewModel.isEditMode == .active {
            viewModel.toggleSelection(for: file)
        } else if file.isDirectory {
            navigateToDirectory = file.url
        } else {
            openFile(in: file)
        }
    }
    
    private func openFile(in file: FileItem) {
        if file.isP12Certificate {
            onImportCertificate(file)
        } else if file.isMobileProvision {
            onImportProvisioningProfile(file)
        } else if file.isPlistFile || file.isEntitlementsFile {
            plistFileURL = file.url
        } else if file.isTextFile || file.isCodeFile {
            textEditorFileURL = file.url
        } else if file.isImageFile {
            quickLookFileURL = file.url
        } else if file.isLocalModelFile {
            // Model weights are opaque binaries — there is nothing to preview.
            // Show metadata + how to use it with the Local Model provider instead.
            localModelInfoFileURL = file.url
        } else {
            // Default: try Quick Look preview
            quickLookFileURL = file.url
        }
    }
    
    // MARK: - Context Menu
    
    @ViewBuilder
    private func fileActionButtons() -> some View {
        // Preview
        if !file.isDirectory && !file.isLocalModelFile && !file.isP12Certificate && !file.isMobileProvision && !file.isIPA {
            Button {
                quickLookFileURL = file.url
            } label: {
                Label("Preview", systemImage: "eye")
            }
        }

        // Model Info
        if file.isLocalModelFile {
            Button {
                localModelInfoFileURL = file.url
            } label: {
                Label("Model Info", systemImage: "cpu")
            }
        }
        
        // Text Editor
        if file.isTextFile || file.isCodeFile {
            Button {
                textEditorFileURL = file.url
            } label: {
                Label("Text Editor", systemImage: "doc.plaintext")
            }
        }
        
        // Plist Editor
        if file.isPlistFile || file.isEntitlementsFile {
            Button {
                plistFileURL = file.url
            } label: {
                Label("Plist Editor", systemImage: "list.bullet.rectangle")
            }
        }
        
        // Hex Editor
        if !file.isDirectory && !file.isLocalModelFile && !file.isP12Certificate && !file.isMobileProvision && !file.isIPA {
            Button {
                hexEditorFileURL = file.url
            } label: {
                Label("Hex Editor", systemImage: "doc.text")
            }
        }
        
        // Certificate Import
        if file.isP12Certificate {
            Button {
                onImportCertificate(file)
            } label: {
                Label("Import Certificate", systemImage: "key.fill")
            }
        }

        // Provisioning profile import
        if file.isMobileProvision {
            Button {
                onImportProvisioningProfile(file)
            } label: {
                Label("Import Provisioning Profile", systemImage: "doc.text.badge.plus")
            }
        }
        
        // IPA Import to Library
        if file.isIPA {
            Button {
                onImportIPA(file)
            } label: {
                Label("Import to App Library", systemImage: "square.grid.2x2")
            }
        }
        
        // Package App as IPA
        if file.isAppDirectory {
            Button {
                onPackageApp(file)
            } label: {
                Label("Package as IPA", systemImage: "doc.zipper")
            }
        }
        
        // Extract Archive
        if file.isArchive {
            Button {
                onExtractArchive(file)
            } label: {
                Label("Extract", systemImage: "doc.zipper")
            }
        }
        
        Divider()
        
        // Share
        if !file.isDirectory {
            Button {
                shareFile()
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
        
        // Rename
        Button {
            showRenameDialog()
        } label: {
            Label("Rename", systemImage: "pencil")
        }

        Divider()
        
        // Delete
        Button(role: .destructive) {
            viewModel.deleteFile(file)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }
    
    // MARK: - Swipe Actions
    
    @ViewBuilder
    private func swipeActionButtons() -> some View {
        Button(role: .destructive) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                viewModel.deleteFile(file)
            }
        } label: {
            Label("Delete", systemImage: "trash")
        }
        
        Button {
            showRenameDialog()
        } label: {
            Label("Rename", systemImage: "pencil")
        }
        .tint(.blue)
    }
    
    // MARK: - Helper Actions
    
    private func showRenameDialog() {
        newName = file.name
        showingRename = true
    }

    private func shareFile() {
        showingShare = true
    }
}
