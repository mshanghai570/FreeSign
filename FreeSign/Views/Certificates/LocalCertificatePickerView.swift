import SwiftUI

// MARK: - LocalCertificatePickerView

/// Lists the `.p12` / `.pfx` files already inside the app's container and lets
/// one be selected. This exists because the system document picker sits outside
/// the app: if it fails to present or return a selection, the certificate can
/// still be imported from storage the app itself can read.
struct LocalCertificatePickerView: View {
    let onSelect: (URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var files: [FileEntry] = []
    @State private var isScanning = true

    struct FileEntry: Identifiable, Hashable {
        let url: URL
        var id: String { url.path }
        var displayPath: String
        var size: Int64
    }

    var body: some View {
        NavigationStack {
            Group {
                if isScanning {
                    LoadingOverlay(message: "Scanning app storage…")
                } else if files.isEmpty {
                    EmptyStateView(
                        icon: "key.slash",
                        title: "No Certificates In App Storage",
                        message: "Add a .p12 to the Files tab first, or import\none with the system file picker.",
                        actionTitle: nil,
                        action: nil
                    )
                } else {
                    list
                }
            }
            .background(AppColors.background)
            .appNavigationTitle("Choose Certificate")
            .appNavigationStyle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundColor(AppColors.secondaryText)
                }
            }
        }
        .onAppear(perform: scan)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(files) { entry in
                    Button {
                        ImportDiagnostics.shared.log(
                            "in-app chooser: selected",
                            "path=\(entry.url.path) bytes=\(entry.size)"
                        )
                        onSelect(entry.url)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(AppColors.warning.opacity(0.15))
                                    .frame(width: 40, height: 40)
                                Image(systemName: "key.fill")
                                    .foregroundColor(AppColors.warning)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.url.lastPathComponent)
                                    .font(AppFont.body)
                                    .foregroundColor(AppColors.primaryText)
                                    .lineLimit(1)

                                Text("\(entry.displayPath) · \(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))")
                                    .font(AppFont.small)
                                    .foregroundColor(AppColors.secondaryText)
                                    .lineLimit(1)
                                    .truncationMode(.head)
                            }

                            Spacer()

                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(AppColors.disabledText)
                        }
                        .padding(12)
                        .background(AppColors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Scan

    private func scan() {
        let fm = FileManager.default
        guard let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
            isScanning = false
            return
        }

        var found: [FileEntry] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey]

        if let enumerator = fm.enumerator(
            at: documents,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                let ext = url.pathExtension.lowercased()
                guard ext == "p12" || ext == "pfx" else { continue }
                let values = try? url.resourceValues(forKeys: Set(keys))
                if values?.isDirectory == true { continue }

                var display = url.deletingLastPathComponent().lastPathComponent
                if display == "Documents" || display.isEmpty { display = "Documents" }

                found.append(
                    FileEntry(
                        url: url,
                        displayPath: display,
                        size: Int64(values?.fileSize ?? 0)
                    )
                )
            }
        }

        files = found.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
        isScanning = false
        ImportDiagnostics.shared.log(
            "in-app chooser: scan complete",
            "found=\(files.count) certificate file(s) in \(documents.path)"
        )
    }
}
