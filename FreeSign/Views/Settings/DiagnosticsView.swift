import SwiftUI
import UIKit

// MARK: - DiagnosticsView

/// Shows the import diagnostics trail. FreeSign is sideloaded, so this screen
/// *is* the debugging surface: it exposes what the app actually did, stage by
/// stage, and can export the log so it can be handed off.
struct DiagnosticsView: View {
    @ObservedObject private var diagnostics = ImportDiagnostics.shared

    @Environment(\.dismiss) private var dismiss
    @State private var shareURL: URL?
    @State private var showClearConfirmation = false
    @State private var showOnlyFailures = false
    @State private var searchText = ""
    @State private var copied = false

    private var visibleLines: [String] {
        var result = diagnostics.lines
        if showOnlyFailures {
            result = result.filter { $0.contains("⛔️") || $0.contains("FAILED") }
        }
        if !searchText.isEmpty {
            result = result.filter { $0.localizedCaseInsensitiveContains(searchText) }
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            statusHeader

            if visibleLines.isEmpty {
                emptyState
            } else {
                logList
            }

            actionBar
        }
        .background(AppColors.background)
        .appNavigationTitle("Import Diagnostics")
        .appNavigationStyle()
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Filter log")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
                    .foregroundColor(ThemeManager.shared.accentColor)
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        shareURL = diagnostics.makeShareableCopy()
                    } label: {
                        Label("Share Log File", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        UIPasteboard.general.string = diagnostics.exportText
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                    } label: {
                        Label(copied ? "Copied" : "Copy to Clipboard", systemImage: "doc.on.doc")
                    }

                    Button(role: .destructive) {
                        showClearConfirmation = true
                    } label: {
                        Label("Clear Log", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundColor(ThemeManager.shared.accentColor)
                }
                .accessibilityIdentifier("diagnostics.menu")
            }
        }
        .sheet(isPresented: Binding(
            get: { shareURL != nil },
            set: { if !$0 { shareURL = nil } }
        )) {
            if let shareURL {
                ActivityShareSheet(items: [shareURL])
            }
        }
        .alert("Clear Diagnostics Log?", isPresented: $showClearConfirmation) {
            Button("Clear", role: .destructive) { diagnostics.clear() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This erases the recorded import trail on this device.")
        }
        .onAppear { diagnostics.beginSessionIfNeeded() }
    }

    // MARK: - Header

    private var statusHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: diagnostics.failureCount > 0
                      ? "exclamationmark.triangle.fill"
                      : "checkmark.seal.fill")
                    .foregroundColor(diagnostics.failureCount > 0 ? AppColors.warning : AppColors.success)

                Text(diagnostics.failureCount > 0
                     ? "\(diagnostics.failureCount) failure(s) recorded"
                     : "No failures recorded")
                    .font(AppFont.headline)
                    .foregroundColor(AppColors.primaryText)

                Spacer()

                Text("\(diagnostics.lines.count) lines")
                    .font(AppFont.small)
                    .foregroundColor(AppColors.secondaryText)
            }

            if let lastError = diagnostics.lastError {
                Text(lastError)
                    .font(AppFont.small)
                    .foregroundColor(AppColors.destructive)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Log file: Documents/Diagnostics/import-diagnostics.log")
                .font(AppFont.small)
                .foregroundColor(AppColors.disabledText)
                .lineLimit(1)
                .truncationMode(.head)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(AppColors.surface)
    }

    // MARK: - List

    private var logList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(visibleLines.enumerated()), id: \.offset) { index, line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(color(for: line))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .id(index)
                    }
                }
                .padding(.vertical, 8)
            }
            .onChange(of: diagnostics.lines.count) { _, _ in
                guard !showOnlyFailures, searchText.isEmpty else { return }
                withAnimation(.linear(duration: 0.15)) {
                    proxy.scrollTo(visibleLines.count - 1, anchor: .bottom)
                }
            }
        }
    }

    private func color(for line: String) -> Color {
        if line.contains("⛔️") { return AppColors.destructive }
        if line.contains("✅") { return AppColors.success }
        if line.contains("─────────") { return AppColors.secondaryText }
        if line.contains("•") { return AppColors.info }
        return AppColors.primaryText
    }

    private var emptyState: some View {
        EmptyStateView(
            icon: "stethoscope",
            title: "No Log Entries",
            message: "Import a certificate or a file and the app\nwill record every stage here.",
            actionTitle: nil,
            action: nil
        )
    }

    // MARK: - Footer

    private var actionBar: some View {
        VStack(spacing: 10) {
            Toggle(isOn: $showOnlyFailures) {
                Text("Show only failures")
                    .font(AppFont.body)
                    .foregroundColor(AppColors.primaryText)
            }
            .tint(ThemeManager.shared.accentColor)
            .padding(.horizontal, 16)

            Button {
                shareURL = diagnostics.makeShareableCopy()
            } label: {
                Label("Share Log File", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(AppPrimaryButtonStyle())
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 12)
        .background(AppColors.surface)
        .accessibilityIdentifier("diagnostics.actions")
    }
}
