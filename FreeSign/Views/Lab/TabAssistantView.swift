import SwiftUI

// MARK: - Tab Context

/// A snapshot of the screen that opened the assistant. `details` contains only
/// user-visible, non-secret data so each provider receives the information that
/// actually appears in the active tab.
struct TabContext: AIContext {
    let sourceView: String
    let action: AIAction
    let summary: String
    let details: [String: Any]

    var payload: [String: Any] {
        ["tab": sourceView, "summary": summary].merging(details) { _, latest in latest }
    }

    enum CodingKeys: String, CodingKey {
        case sourceView, action, summary
    }

    init(sourceView: String, action: AIAction, summary: String, details: [String: Any] = [:]) {
        self.sourceView = sourceView
        self.action = action
        self.summary = summary
        self.details = details
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sourceView = try container.decode(String.self, forKey: .sourceView)
        action = try container.decode(AIAction.self, forKey: .action)
        summary = try container.decode(String.self, forKey: .summary)
        details = [:]
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(sourceView, forKey: .sourceView)
        try container.encode(action, forKey: .action)
        try container.encode(summary, forKey: .summary)
    }
}

// MARK: - Tab Assistant Button

/// Toolbar button that opens a persisted conversation scoped to the current tab.
struct TabAssistantButton: View {
    let sourceView: String
    let summary: String
    var details: [String: Any] = [:]

    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Image(systemName: "brain")
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(ThemeManager.shared.accentColor)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Lab Assistant for \(sourceView)")
        .accessibilityIdentifier("tabAssistant.\(sourceView)")
        .sheet(isPresented: $isPresented) {
            TabAssistantView(sourceView: sourceView, summary: summary, details: details)
        }
    }
}

// MARK: - Tab Assistant View

/// Chat-style assistant available from every primary tab. The conversation is
/// preserved per tab while its system prompt is rebuilt with a fresh context
/// snapshot on each request.
struct TabAssistantView: View {
    let sourceView: String
    let summary: String
    var details: [String: Any] = [:]
    var isWorkstation = false

    @Environment(\.dismiss) private var dismiss
    @State private var messages: [AIMessage] = []
    @State private var inputText = ""
    @State private var isGenerating = false
    @State private var requestTask: Task<Void, Never>?
    /// Partial assistant response shown live while the provider stream is open.
    /// Finalized into a persisted message once the stream completes.
    @State private var streamingText: String?

    // The AI tab is a plain chat. Explain / Summarize / Analyze prompts stay on
    // the per-tab brain button, which already builds them from tab context.
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isWorkstation {
                    workstationProviderBar
                } else {
                    contextBanner
                }

                Divider().background(AppColors.cardBorder)

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 12) {
                            if messages.isEmpty {
                                emptyChatPrompt
                            } else {
                                ForEach(messages) { message in
                                    messageBubble(message)
                                        .id(message.id)
                                }
                            }
                            if isGenerating {
                                if let streamingText, !streamingText.isEmpty {
                                    messageBubble(.assistant(streamingText))
                                        .id("streaming")
                                } else {
                                    HStack(spacing: 8) {
                                        ProgressView().tint(ThemeManager.shared.accentColor)
                                        Text("Thinking…")
                                            .font(AppFont.caption)
                                            .foregroundColor(AppColors.secondaryText)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 4)
                                    .id("thinking")
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    .scrollContentBackground(.hidden)
                    .onChange(of: messages.count) { _ in
                        scrollToLatest(using: proxy)
                    }
                    .onChange(of: isGenerating) { _ in
                        scrollToLatest(using: proxy)
                    }
                    .onChange(of: streamingText) { _ in
                        scrollToLatest(using: proxy)
                    }
                }

                inputBar
            }
            .background(ThemeManager.shared.backgroundView.allowsHitTesting(false))
            .navigationTitle(isWorkstation ? "AI Workstation" : "Lab Assistant")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isWorkstation {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") {
                            requestTask?.cancel()
                            dismiss()
                        }
                        .foregroundColor(AppColors.secondaryText)
                    }
                } else {
                    ToolbarItem(placement: .primaryAction) {
                        NavigationLink {
                            LabNotebookView()
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                        }
                        .accessibilityLabel("Saved conversations")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        NavigationLink {
                            AssistantSettingsView()
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                        }
                        .accessibilityLabel("AI providers and settings")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(role: .destructive) {
                        messages.removeAll()
                        AIService.shared.clearConversation(for: sourceView)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(messages.isEmpty || isGenerating)
                    .accessibilityLabel("Clear \(sourceView) assistant conversation")
                }
            }
        }
        .task(id: sourceView) {
            messages = AIService.shared.messages(for: sourceView)
        }
        .onChange(of: AIService.shared.conversations.map(\.updatedAt)) { _, _ in
            if !isGenerating {
                messages = AIService.shared.messages(for: sourceView)
            }
        }
        .onDisappear {
            requestTask?.cancel()
        }
    }

    // MARK: - Context banner

    private var workstationProviderBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "brain")
                .foregroundStyle(ThemeManager.shared.accentColor)
            if let provider = AISettings.shared.activeProvider {
                Menu {
                    ForEach(AISettings.shared.providerConfigs) { config in
                        Button {
                            AISettings.shared.setActiveProvider(id: config.id)
                            AIService.shared.refreshActiveProvider()
                        } label: {
                            Label(config.name, systemImage: config.id == provider.id ? "checkmark.circle.fill" : "circle")
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(provider.name).font(AppFont.body)
                        Text(provider.modelName).font(AppFont.caption).foregroundStyle(AppColors.secondaryText)
                    }
                    Image(systemName: "chevron.down").font(.caption)
                }
                .disabled(isGenerating)
                .accessibilityLabel("Active provider: \(provider.name). Switch provider")
            } else {
                NavigationLink("Add AI Provider") { AssistantSettingsView() }
            }
            Spacer()
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var contextBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 14))
                .foregroundColor(ThemeManager.shared.accentColor)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 2) {
                Text("Context: \(sourceView)")
                    .font(AppFont.caption.bold())
                    .foregroundColor(AppColors.primaryText)
                Text(summary)
                    .font(AppFont.caption)
                    .foregroundColor(AppColors.secondaryText)
                    .lineLimit(3)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.surface.opacity(0.6))
    }

    // MARK: - Empty state

    /// What an empty conversation shows instead of the old quick-action list.
    private var emptyChatPrompt: some View {
        VStack(spacing: 10) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 36))
                .foregroundColor(AppColors.disabledText)
            Text("Start a conversation")
                .font(AppFont.body.bold())
                .foregroundColor(AppColors.primaryText)
            Text("Ask anything — use the brain icon on any tab\nto explain, summarize, or analyze that screen.")
                .font(AppFont.small)
                .foregroundColor(AppColors.secondaryText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    // MARK: - Messages

    @ViewBuilder
    private func messageBubble(_ message: AIMessage) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if message.role == .user {
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(message.content)
                        .font(AppFont.body)
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(ThemeManager.shared.accentColor)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    messageTimestamp(message)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(message.content)
                        .font(AppFont.body)
                        .foregroundColor(AppColors.primaryText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(AppColors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .textSelection(.enabled)
                    messageTimestamp(message)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Spacer()
            }
        }
        .padding(.horizontal, 4)
    }

    private func messageTimestamp(_ message: AIMessage) -> some View {
        Text(message.timestamp.formatted(date: .omitted, time: .shortened))
            .font(AppFont.caption2)
            .foregroundColor(AppColors.disabledText)
    }

    // MARK: - Input

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField("Ask about this tab…", text: $inputText, axis: .vertical)
                .font(AppFont.body)
                .foregroundColor(AppColors.primaryText)
                .lineLimit(1...4)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(AppColors.surface)
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(AppColors.cardBorder, lineWidth: 1))
                .disabled(isGenerating)
                .accessibilityIdentifier("assistant.input")
                .submitLabel(.send)
                .onSubmit { sendQuestion() }

            Button { sendQuestion() } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .foregroundColor(canSend ? ThemeManager.shared.accentColor : AppColors.disabledText)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel("Send assistant message")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Rectangle().fill(AppColors.surface.opacity(0.95)).ignoresSafeArea(edges: .bottom))
    }

    private var canSend: Bool {
        !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isGenerating
    }

    // MARK: - Actions

    private func sendQuestion() {
        let question = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isGenerating else { return }
        guard AISettings.shared.hasActiveProvider else {
            append(.assistant("Please configure and activate an AI provider in Settings → Lab Assistant to use this feature."))
            return
        }

        let history = messages
        inputText = ""
        append(.user(question))
        isGenerating = true
        performRequest(action: .custom, question: question, history: history)
    }

    private func performRequest(action: AIAction, question: String?, history: [AIMessage]) {
        requestTask?.cancel()
        requestTask = Task {
            do {
                let context = TabContext(
                    sourceView: sourceView,
                    action: action,
                    summary: summary,
                    details: details
                )
                let stream = try await AIService.shared.respond(
                    to: action,
                    context: context,
                    userQuestion: question,
                    history: history
                )
                try await consume(stream)
            } catch is CancellationError {
                await MainActor.run {
                    streamingText = nil
                    isGenerating = false
                }
            } catch {
                await fail(with: error)
            }
        }
    }

    private func consume(_ stream: AsyncThrowingStream<String, Error>) async throws {
        var fullResponse = ""
        for try await chunk in stream {
            fullResponse += chunk
            let partial = fullResponse
            await MainActor.run { streamingText = partial }
        }
        guard !fullResponse.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AIError.emptyResponse
        }
        await MainActor.run {
            streamingText = nil
            append(.assistant(fullResponse))
            isGenerating = false
        }
    }

    private func fail(with error: Error) async {
        await MainActor.run {
            streamingText = nil
            append(.assistant("Unable to respond: \(error.localizedDescription)"))
            isGenerating = false
        }
    }

    private func append(_ message: AIMessage) {
        withAnimation(.easeOut(duration: 0.2)) {
            messages.append(message)
        }
        AIService.shared.saveConversation(
            messages: messages,
            sourceView: sourceView,
            contextSummary: summary
        )
    }

    private func scrollToLatest(using proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            if isGenerating {
                if streamingText != nil {
                    proxy.scrollTo("streaming", anchor: .bottom)
                } else {
                    proxy.scrollTo("thinking", anchor: .bottom)
                }
            } else if let id = messages.last?.id {
                proxy.scrollTo(id, anchor: .bottom)
            }
        }
    }
}

#Preview {
    TabAssistantButton(
        sourceView: "Library",
        summary: "5 imported apps, 2 signed apps, and 3 certificates.",
        details: ["selectedSection": "Imported"]
    )
}
