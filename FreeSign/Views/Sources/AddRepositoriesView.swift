import SwiftUI

// MARK: - Add Repositories View

/// Lets users paste any number of repositories at once in any mix of formats —
/// plain source URLs, Cydia/Sileo "deb https://host ./" lines, JSON containing
/// source URLs, or complete AltStore/AltSource source JSON that is added
/// directly — then shows per-entry results before confirming which ones to add.
struct AddRepositoriesView: View {
    @Environment(\.dismiss) var dismiss
    @StateObject private var vm = AddRepositoriesVM()

    var body: some View {
        NavigationStack {
            ZStack {
                AppColors.background.ignoresSafeArea()

                switch vm.phase {
                case .input:   InputPhaseView(vm: vm, onDismiss: { dismiss() })
                case .fetching: FetchingPhaseView(vm: vm)
                case .results:  ResultsPhaseView(vm: vm, onDismiss: { dismiss() })
                }
            }
            .navigationBarHidden(true)
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - View Model

@MainActor
final class AddRepositoriesVM: ObservableObject {

    enum Phase { case input, fetching, results }

    @Published var phase: Phase = .input

    // Input phase
    @Published var pasteText: String = ""
    @Published var urlStates: [URLFetchState] = []
    /// Entry ids the user removed from the detected list.
    @Published var excludedEntryIDs: Set<UUID> = []

    // Paste parsing cache — parsed once per pasteText change, not per render.
    private var parsedTextCache: String?
    private var parsedEntriesCache: [PastedRepositoryEntry] = []

    private var allPastedEntries: [PastedRepositoryEntry] {
        if parsedTextCache != pasteText {
            parsedTextCache = pasteText
            parsedEntriesCache = SourceFetcher.parsePastedRepositories(from: pasteText)
        }
        return parsedEntriesCache
    }

    /// Everything currently detected and not removed: repository URLs to fetch
    /// plus complete AltStore/AltSource JSON blobs to add directly.
    var pastedEntries: [PastedRepositoryEntry] {
        allPastedEntries
            .filter { !excludedEntryIDs.contains($0.id) }
            .filter { entry in
                switch entry.kind {
                case .repositoryURL(let url):
                    return !AppDataManager.shared.sources.contains { $0.url == url }
                case .inlineSource:
                    return true
                }
            }
    }

    var urlEntryCount: Int { pastedEntries.filter { !$0.isInlineSource }.count }
    var inlineEntryCount: Int { pastedEntries.filter { $0.isInlineSource }.count }
    var hasInlineEntries: Bool { inlineEntryCount > 0 }

    /// Human-readable detection summary for the status line.
    var detectionSummary: String {
        var parts: [String] = []
        if urlEntryCount > 0 {
            parts.append("\(urlEntryCount) source URL\(urlEntryCount == 1 ? "" : "s")")
        }
        if inlineEntryCount > 0 {
            parts.append("\(inlineEntryCount) pasted JSON source\(inlineEntryCount == 1 ? "" : "s")")
        }
        return parts.joined(separator: " · ")
    }

    var actionButtonTitle: String {
        guard !pastedEntries.isEmpty else { return "Nothing to Add" }
        switch (urlEntryCount, inlineEntryCount) {
        case (let urls, 0):
            return "Fetch \(urls) Source\(urls == 1 ? "" : "s")"
        case (0, let inline):
            return "Read \(inline) Pasted Source\(inline == 1 ? "" : "s")"
        default:
            return "Fetch \(urlEntryCount) · Read \(inlineEntryCount)"
        }
    }

    // Computed from pasteText — URLs that were detected but are already added.
    var detectedURLs: [String] {
        allPastedEntries.compactMap {
            if case .repositoryURL(let url) = $0.kind { return url }
            return nil
        }
    }

    var alreadyAddedCount: Int {
        detectedURLs
            .filter { url in AppDataManager.shared.sources.contains { $0.url == url } }
            .count
    }

    // Results phase
    var successResults: [URLFetchState] { urlStates.filter { $0.succeeded } }
    var failedResults:  [URLFetchState] { urlStates.filter { !$0.succeeded && !$0.isPending } }

    // MARK: - Actions

    func exclude(_ entry: PastedRepositoryEntry) {
        excludedEntryIDs.insert(entry.id)
    }

    func clearPaste() {
        pasteText = ""
        excludedEntryIDs = []
    }

    func startFetch() {
        let entries = pastedEntries
        guard !entries.isEmpty else { return }

        var states: [URLFetchState] = []
        for entry in entries {
            switch entry.kind {
            case .repositoryURL(let url):
                states.append(URLFetchState(url: url))
            case .inlineSource(let json, let name):
                states.append(URLFetchState(
                    url: SourceFetcher.inlineSourceURL(id: entry.id),
                    displayName: name,
                    inlineJSON: json
                ))
            }
        }
        urlStates = states
        phase = .fetching

        Task {
            await withTaskGroup(of: Void.self) { group in
                for (i, state) in states.enumerated() {
                    if let json = state.inlineJSON {
                        let name = state.displayName
                        group.addTask { [weak self] in
                            guard let self else { return }
                            await self.parseInlineOne(index: i, json: json, displayName: name)
                        }
                    } else {
                        let url = state.url
                        group.addTask { [weak self] in
                            guard let self else { return }
                            await self.fetchOne(index: i, url: url)
                        }
                    }
                }
            }
            // Move to results once all done
            phase = .results
        }
    }

    private func fetchOne(index: Int, url: String) async {
        await MainActor.run { urlStates[index].isLoading = true }
        let result = await SourceFetcher.shared.fetchSource(urlString: url)
        await MainActor.run {
            urlStates[index].isLoading = false
            urlStates[index].fetchResult = result
        }
    }

    /// "Fetches" a pasted AltStore/AltSource JSON blob by parsing it locally —
    /// no network round-trip is needed.
    private func parseInlineOne(index: Int, json: String, displayName: String?) async {
        await MainActor.run { urlStates[index].isLoading = true }
        guard index < urlStates.count else { return }
        let pseudoURL = urlStates[index].url
        let fallbackName = displayName ?? "Pasted Repository"
        let result: SourceFetchResult
        do {
            let source = try await SourceFetcher.shared.parsePastedSource(
                jsonText: json,
                sourceURL: pseudoURL,
                fallbackName: fallbackName
            )
            result = SourceFetchResult(url: pseudoURL, source: source, error: nil)
        } catch {
            result = SourceFetchResult(url: pseudoURL, source: nil, error: error.localizedDescription)
        }
        await MainActor.run {
            urlStates[index].isLoading = false
            urlStates[index].fetchResult = result
        }
    }

    func retryFailed() {
        var parts: [String] = []
        for state in failedResults {
            if let json = state.inlineJSON {
                parts.append(json)
            } else {
                parts.append(state.url)
            }
        }
        pasteText = parts.joined(separator: "\n\n")
        excludedEntryIDs = []
        urlStates = []
        phase = .input
    }

    func addSuccessful(then dismiss: () -> Void) {
        for state in successResults {
            if let source = state.fetchResult?.source {
                AppDataManager.shared.addSource(source)
            }
        }
        dismiss()
    }
}

// MARK: - URL Fetch State

struct URLFetchState: Identifiable {
    var id: String { url }
    let url: String
    /// Human-readable name for inline (pasted JSON) sources.
    var displayName: String? = nil
    /// Raw JSON for inline sources; parsed locally instead of fetched.
    var inlineJSON: String? = nil
    var isLoading: Bool = false
    var fetchResult: SourceFetchResult? = nil

    var isPending:  Bool { !isLoading && fetchResult == nil }
    var succeeded:  Bool { fetchResult?.succeeded == true }
    var errorText:  String? { fetchResult?.error }

    var isInlineSource: Bool { inlineJSON != nil }

    var displayHost: String {
        displayName ?? URL(string: url)?.host ?? url
    }
}

// MARK: - Input Phase

private struct InputPhaseView: View {
    @ObservedObject var vm: AddRepositoriesVM
    let onDismiss: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // ── Navigation bar ─────────────────────────────────────────────
            HStack {
                Spacer()
                Text("Add Repositories")
                    .font(AppFont.headline)
                    .foregroundColor(AppColors.primaryText)
                Spacer()
            }
            .overlay(alignment: .trailing) {
                Button("Cancel") { onDismiss() }
                    .font(AppFont.body)
                    .foregroundColor(AppColors.secondaryText)
                    .padding(.trailing, 20)
            }
            .padding(.top, 16)
            .padding(.bottom, 12)

            ScrollView {
                VStack(spacing: 20) {
                    // ── Paste area ─────────────────────────────────────────
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: "link.badge.plus")
                                .foregroundColor(AppColors.accent)
                            Text("Repository URLs")
                                .font(AppFont.caption)
                                .foregroundColor(AppColors.secondaryText)
                        }
                        .padding(.horizontal, 4)

                        ZStack(alignment: .topLeading) {
                            TextEditor(text: $vm.pasteText)
                                .font(AppFont.mono)
                                .foregroundColor(AppColors.primaryText)
                                .scrollContentBackground(.hidden)
                                .focused($isFocused)
                                .frame(minHeight: 130)
                                .padding(14)
                                .background(AppColors.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14)
                                        .stroke(
                                            isFocused ? AppColors.accent : AppColors.cardBorder,
                                            lineWidth: 1
                                        )
                                )

                            if vm.pasteText.isEmpty {
                                Text("Paste any mix of:\n• Source URLs — lines, commas, or \"deb https://host ./\" repo lines\n• JSON containing source URLs, e.g. {\"sources\": [\"https://a/apps.json\"]}\n• AltStore / AltSource source JSON — added directly from its apps")
                                    .font(AppFont.mono)
                                    .foregroundColor(AppColors.disabledText)
                                    .padding(14 + 5)  // match TextEditor padding + inset
                                    .allowsHitTesting(false)
                            }
                        }

                        // Status line
                        HStack(spacing: 8) {
                            if vm.pastedEntries.isEmpty && vm.pasteText.isEmpty {
                                Text("Paste sources above to get started")
                                    .font(AppFont.small)
                                    .foregroundColor(AppColors.disabledText)
                            } else {
                                if vm.pastedEntries.isEmpty && !vm.pasteText.isEmpty {
                                    Label("Nothing recognized — paste source URLs or source JSON", systemImage: "exclamationmark.circle")
                                        .font(AppFont.small)
                                        .foregroundColor(AppColors.warning)
                                } else {
                                    Label("\(vm.detectionSummary) detected",
                                          systemImage: "checkmark.circle.fill")
                                        .font(AppFont.small)
                                        .foregroundColor(AppColors.success)
                                }
                                if vm.alreadyAddedCount > 0 {
                                    Text("·")
                                        .foregroundColor(AppColors.disabledText)
                                    Text("\(vm.alreadyAddedCount) already added")
                                        .font(AppFont.small)
                                        .foregroundColor(AppColors.disabledText)
                                }
                            }
                            Spacer()
                            if !vm.pasteText.isEmpty {
                                Button("Clear") { vm.clearPaste() }
                                    .font(AppFont.small)
                                    .foregroundColor(AppColors.destructive)
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                    .padding(.horizontal, 16)

                    // ── Entry chips ──────────────────────────────────────────
                    if !vm.pastedEntries.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Ready to add:")
                                .font(AppFont.caption)
                                .foregroundColor(AppColors.secondaryText)
                                .padding(.horizontal, 20)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(vm.pastedEntries) { entry in
                                        SourceEntryChip(entry: entry) { vm.exclude(entry) }
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                        .animation(.easeOut(duration: 0.2), value: vm.pastedEntries.count)
                    }

                    // ── Quick-add known repos ──────────────────────────────
                    KnownReposSection { url in
                        if vm.pasteText.isEmpty {
                            vm.pasteText = url
                        } else {
                            vm.pasteText += "\n" + url
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)

            // ── Bottom action bar ──────────────────────────────────────────
            VStack(spacing: 10) {
                Button {
                    isFocused = false
                    vm.startFetch()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: vm.hasInlineEntries ? "doc.text.badge.arrow.down" : "arrow.down.circle.fill")
                        Text(vm.actionButtonTitle)
                    }
                }
                .appPrimaryButton()
                .disabled(vm.pastedEntries.isEmpty)
                .opacity(vm.pastedEntries.isEmpty ? 0.4 : 1)
                .padding(.horizontal, 16)
            }
            .padding(.vertical, 16)
            .background(
                AppColors.background
                    .shadow(color: .black.opacity(0.3), radius: 12, y: -4)
                    .ignoresSafeArea(edges: .bottom)
            )
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    isFocused = false
                }
                .font(AppFont.body.bold())
                .foregroundColor(AppColors.accent)
            }
        }
    }
}

// MARK: - Fetching Phase

private struct FetchingPhaseView: View {
    @ObservedObject var vm: AddRepositoriesVM

    var doneCount:  Int { vm.urlStates.filter { $0.fetchResult != nil }.count }
    var totalCount: Int { vm.urlStates.count }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            VStack(spacing: 8) {
                ProgressView(value: Double(doneCount), total: Double(max(totalCount, 1)))
                    .progressViewStyle(LinearProgressViewStyle())
                    .tint(AppColors.accent)
                    .frame(height: 4)
                    .padding(.horizontal, 20)

                Text("Processing \(doneCount) / \(totalCount)…")
                    .font(AppFont.headline)
                    .foregroundColor(AppColors.primaryText)

                Text(vm.urlStates.contains { $0.isInlineSource }
                     ? "Fetching repositories and reading pasted JSON"
                     : "Querying repositories in parallel")
                    .font(AppFont.caption)
                    .foregroundColor(AppColors.secondaryText)
            }
            .padding(.top, 24)
            .padding(.bottom, 16)

            // Per-URL rows
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(vm.urlStates) { state in
                        FetchProgressRow(state: state)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
        .animation(.easeOut(duration: 0.3), value: doneCount)
    }
}

// MARK: - Results Phase

private struct ResultsPhaseView: View {
    @ObservedObject var vm: AddRepositoriesVM
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Summary header
            VStack(spacing: 6) {
                Image(systemName: summaryIcon)
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(AppColors.accent, AppColors.disabledText.opacity(0.4))
                    .padding(.bottom, 4)

                Text(summaryTitle)
                    .font(AppFont.title)
                    .foregroundColor(AppColors.primaryText)

                Text(summarySubtitle)
                    .font(AppFont.body)
                    .foregroundColor(AppColors.secondaryText)
            }
            .padding(.top, 28)
            .padding(.bottom, 20)

            // Results list
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(vm.urlStates) { state in
                        ResultRow(state: state)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 120)
            }

            // Actions
            VStack(spacing: 10) {
                if !vm.successResults.isEmpty {
                    Button {
                        vm.addSuccessful(then: onDismiss)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus.circle.fill")
                            Text("Add \(vm.successResults.count) Source\(vm.successResults.count == 1 ? "" : "s")")
                        }
                    }
                    .appPrimaryButton()
                    .padding(.horizontal, 16)
                }

                if !vm.failedResults.isEmpty {
                    Button { vm.retryFailed() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.clockwise")
                            Text("Retry \(vm.failedResults.count) Failed")
                        }
                    }
                    .appSecondaryButton()
                    .padding(.horizontal, 16)
                }

                Button("Done") { onDismiss() }
                    .font(AppFont.body)
                    .foregroundColor(AppColors.secondaryText)
                    .padding(.bottom, 4)
            }
            .padding(.vertical, 16)
            .background(
                AppColors.background
                    .shadow(color: .black.opacity(0.3), radius: 12, y: -4)
                    .ignoresSafeArea(edges: .bottom)
            )
        }
    }

    private var summaryIcon: String {
        if vm.failedResults.isEmpty { return "checkmark.seal.fill" }
        if vm.successResults.isEmpty { return "xmark.seal.fill" }
        return "exclamationmark.triangle.fill"
    }

    private var summaryTitle: String {
        if vm.failedResults.isEmpty   { return "All Done" }
        if vm.successResults.isEmpty  { return "All Failed" }
        return "Partially Done"
    }

    private var summarySubtitle: String {
        let s = vm.successResults.count
        let f = vm.failedResults.count
        var parts: [String] = []
        if s > 0 { parts.append("\(s) succeeded") }
        if f > 0 { parts.append("\(f) failed") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Entry Chip

private struct SourceEntryChip: View {
    let entry: PastedRepositoryEntry
    let onRemove: () -> Void

    private var title: String {
        switch entry.kind {
        case .repositoryURL(let url):
            return URL(string: url)?.host ?? url
        case .inlineSource(_, let name):
            return name
        }
    }

    private var icon: String {
        entry.isInlineSource ? "doc.text" : "globe"
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundColor(AppColors.accent)

            Text(title)
                .font(AppFont.small)
                .foregroundColor(AppColors.primaryText)
                .lineLimit(1)

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(AppColors.disabledText)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(AppColors.surface)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(AppColors.cardBorder, lineWidth: 1))
    }
}

// MARK: - Fetch Progress Row

private struct FetchProgressRow: View {
    let state: URLFetchState

    var body: some View {
        HStack(spacing: 12) {
            statusIcon
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(state.displayHost)
                    .font(AppFont.subhead)
                    .foregroundColor(AppColors.primaryText)
                    .lineLimit(1)
                Text(state.isInlineSource ? "Pasted JSON · added directly" : state.url)
                    .font(AppFont.small)
                    .foregroundColor(AppColors.disabledText)
                    .lineLimit(1)
            }

            Spacer()

            if let result = state.fetchResult, result.succeeded,
               let source = result.source {
                Text("\(source.apps.count) apps")
                    .font(AppFont.small)
                    .foregroundColor(AppColors.secondaryText)
            }
        }
        .padding(14)
        .background(AppColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(statusBorderColor, lineWidth: 1))
        .animation(.easeOut(duration: 0.3), value: state.isLoading)
    }

    @ViewBuilder
    private var statusIcon: some View {
        if state.isPending {
            Circle()
                .stroke(AppColors.disabledText, lineWidth: 2)
                .frame(width: 20, height: 20)
        } else if state.isLoading {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle())
                .tint(AppColors.accent)
                .scaleEffect(0.8)
        } else if state.succeeded {
            Image(systemName: "checkmark.circle.fill")
                .foregroundColor(AppColors.success)
                .font(.system(size: 20))
                .transition(.scale.combined(with: .opacity))
        } else {
            Image(systemName: "xmark.circle.fill")
                .foregroundColor(AppColors.destructive)
                .font(.system(size: 20))
                .transition(.scale.combined(with: .opacity))
        }
    }

    private var statusBorderColor: Color {
        if state.succeeded { return AppColors.success.opacity(0.3) }
        if state.fetchResult != nil && !state.succeeded { return AppColors.destructive.opacity(0.3) }
        return AppColors.cardBorder
    }
}

// MARK: - Result Row

private struct ResultRow: View {
    let state: URLFetchState

    var body: some View {
        HStack(spacing: 14) {
            if state.succeeded {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(AppColors.success.opacity(0.12))
                        .frame(width: 40, height: 40)
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(AppColors.success)
                }
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(AppColors.destructive.opacity(0.12))
                        .frame(width: 40, height: 40)
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(AppColors.destructive)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(state.fetchResult?.source?.name ?? state.displayHost)
                    .font(AppFont.subhead)
                    .foregroundColor(AppColors.primaryText)
                    .lineLimit(1)

                if state.succeeded, let source = state.fetchResult?.source {
                    Text("\(source.apps.count) app\(source.apps.count == 1 ? "" : "s") · \(state.displayHost)")
                        .font(AppFont.small)
                        .foregroundColor(AppColors.secondaryText)
                } else if let err = state.errorText {
                    Text(err)
                        .font(AppFont.small)
                        .foregroundColor(AppColors.destructive)
                        .lineLimit(2)
                }
            }

            Spacer()
        }
        .padding(14)
        .background(AppColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(state.succeeded
                        ? AppColors.success.opacity(0.25)
                        : AppColors.destructive.opacity(0.25),
                        lineWidth: 1)
        )
    }
}

// MARK: - Known Repos Section

private struct KnownReposSection: View {
    let onSelect: (String) -> Void

    // A curated starter list
    private let repos: [(name: String, url: String, description: String)] = [
        ("AltStore",    "https://apps.altstore.io",                               "Official AltStore source"),
        ("Havoc",       "https://havoc.app/api/cydia",                            "Popular paid apps"),
        ("PolyMars",    "https://repo.polymars.dev/altstore/apps.json",           "Indie games & utilities"),
        ("Quiprr",      "https://quiprr.dev/repo.json",                           "Tweaks & tools"),
        ("WhisperMint", "https://whispermint.com/apps.json",                      "Community source"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Popular Sources")
                .font(AppFont.caption)
                .foregroundColor(AppColors.secondaryText)
                .padding(.horizontal, 20)

            VStack(spacing: 1) {
                ForEach(repos, id: \.url) { repo in
                    let isAdded = AppDataManager.shared.sources.contains { $0.url == repo.url }

                    Button {
                        if !isAdded { onSelect(repo.url) }
                    } label: {
                        HStack(spacing: 12) {
                            AccentIconBackground(systemName: "globe", size: 36, iconSize: 16)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(repo.name)
                                    .font(AppFont.subhead)
                                    .foregroundColor(isAdded ? AppColors.disabledText : AppColors.primaryText)
                                Text(repo.description)
                                    .font(AppFont.small)
                                    .foregroundColor(AppColors.disabledText)
                            }

                            Spacer()

                            if isAdded {
                                StatusBadge(text: "Added", color: AppColors.success)
                            } else {
                                Image(systemName: "plus.circle")
                                    .font(.system(size: 16))
                                    .foregroundColor(AppColors.accent)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(isAdded)

                    if repo.url != repos.last?.url {
                        AppDivider(leadingPadding: 64)
                    }
                }
            }
            .background(AppColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(AppColors.cardBorder, lineWidth: 1))
            .padding(.horizontal, 16)
        }
    }
}

// MARK: - Array dedup helper


