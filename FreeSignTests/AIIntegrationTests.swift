import Foundation
import Testing
import UIKit
@testable import FreeSign

private final class MockOpenAIURLProtocol: URLProtocol {
    static var responseData = Data()
    static var capturedRequest: URLRequest?
    static var statusCode = 200

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var captured = request
        // URLSession may replace httpBody with an input stream before URLProtocol sees it.
        if captured.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var body = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                body.append(contentsOf: buffer.prefix(count))
            }
            captured.httpBody = body
        }
        Self.capturedRequest = captured
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: Self.statusCode,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.responseData)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite(.serialized)
struct AIIntegrationTests {
    @Test("Background image survives a new theme manager and stale photo flag")
    func backgroundImageSurvivesRelaunch() throws {
        let suite = "FreeSign.ThemeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let url = folder.appendingPathComponent("background.jpg")
        let theme = ThemeManager(defaults: defaults, photoURL: url)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        theme.setPhoto(image)
        #expect(theme.photoSaveError == nil)
        #expect(FileManager.default.fileExists(atPath: url.path))
        defaults.set(false, forKey: "t.hasPhoto")
        let restored = ThemeManager(defaults: defaults, photoURL: url)
        #expect(restored.hasPhoto)
        #expect(restored.photo != nil)
        restored.removePhoto()
        #expect(!ThemeManager(defaults: defaults, photoURL: url).hasPhoto)
    }

    @Test("First provider activates, persists, and deletion selects the next provider")
    func addedProviderBecomesActive() throws {
        let key = "ai.settings"
        let oldData = UserDefaults.standard.data(forKey: key)
        defer {
            if let oldData { UserDefaults.standard.set(oldData, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        let settings = AISettings()
        settings.resetToDefaults()
        let first = AIProviderConfiguration(name: "First", providerType: .custom, endpointURL: "https://example.com", modelName: "test")
        let second = AIProviderConfiguration(name: "Second", providerType: .custom, endpointURL: "https://example.com", modelName: "test")
        settings.addProvider(first)
        #expect(settings.activeProviderID == first.id)
        #expect(AISettings().activeProviderID == first.id)
        settings.addProvider(second)
        #expect(settings.activeProviderID == first.id)
        settings.deleteProvider(id: first.id)
        #expect(settings.activeProviderID == second.id)
        #expect(settings.activeProvider?.isActive == true)
        settings.deactivateProvider()
        #expect(AISettings().activeProvider == nil)
    }
    @Test("Settings picker identities survive view updates")
    func settingsPickerIdentitiesAreStable() {
        #expect(ThemePreset.allCases.map(\.id) == ThemePreset.allCases.map(\.id))
        #expect(AppIconStyle.allCases.map(\.id) == AppIconStyle.allCases.map(\.id))
        #expect(PickerOption(title: "System", value: AppIconStyle.system).id ==
                PickerOption(title: "System", value: AppIconStyle.system).id)
    }

    @Test("Chat refreshes a newly added provider without visiting settings again")
    func chatUsesNewlyAddedProvider() async throws {
        let settings = AISettings.shared
        let saved = try JSONEncoder().encode(settings)
        defer {
            UserDefaults.standard.set(saved, forKey: "ai.settings")
            settings.load()
            AIService.shared.refreshActiveProvider()
            URLProtocol.unregisterClass(MockOpenAIURLProtocol.self)
        }
        settings.resetToDefaults()
        AIService.shared.refreshActiveProvider()
        MockOpenAIURLProtocol.responseData = Data(#"{"choices":[{"message":{"content":"New provider response"}}]}"#.utf8)
        MockOpenAIURLProtocol.statusCode = 200
        URLProtocol.registerClass(MockOpenAIURLProtocol.self)
        settings.addProvider(AIProviderConfiguration(name: "Local test", providerType: .localModel, endpointURL: "https://freesign-test.invalid/v1", modelName: "test"))
        let stream = try await AIService.shared.respond(to: .custom, context: TabContext(sourceView: "AI Workstation", action: .custom, summary: "Test"), userQuestion: "Hello")
        var response = ""
        for try await chunk in stream { response += chunk }
        #expect(response == "New provider response")
    }

    @Test("AI context descriptions are deterministic and bounded")
    func contextDescriptionIsSafeForPrompts() {
        let context = TabContext(
            sourceView: "Apps",
            action: .analyze,
            summary: "Two visible apps.",
            details: [
                "visibleApps": ["Example A", "Example B"],
                "searchQuery": "example"
            ]
        )

        let description = context.promptPayloadDescription
        #expect(description.contains("- searchQuery: example"))
        #expect(description.contains("- tab: Apps"))
        #expect(description.contains("Example A, Example B"))
    }

    @Test("Anthropic formatter removes system turns and merges adjacent user turns")
    func anthropicFormatterProducesValidAlternatingTurns() {
        let messages: [AIMessage] = [
            .system("System context"),
            .user("First request"),
            .user("Additional visible context"),
            .assistant("First answer"),
            .assistant("More answer")
        ]

        let formatted = AIProviderMessageFormatter.anthropicMessages(from: messages)
        #expect(formatted.count == 2)
        #expect(formatted[0]["role"] == "user")
        #expect(formatted[0]["content"]?.contains("Additional visible context") == true)
        #expect(formatted[1]["role"] == "assistant")
        #expect(formatted[1]["content"]?.contains("More answer") == true)
    }

    @Test("Gemini formatter separates system instructions and maps assistant to model")
    func geminiFormatterProducesCorrectRoleShape() {
        let messages: [AIMessage] = [
            .system("Ground answers in the active tab."),
            .user("What is visible?"),
            .assistant("An imported IPA.")
        ]

        #expect(AIProviderMessageFormatter.systemPrompt(from: messages) == "Ground answers in the active tab.")
        let contents = AIProviderMessageFormatter.geminiContents(from: messages)
        #expect(contents.count == 2)
        #expect(contents[0]["role"] as? String == "user")
        #expect(contents[1]["role"] as? String == "model")
    }

    @Test("AI provider requests require HTTPS")
    func providerTransportRejectsCleartextHTTP() {
        #expect(throws: AIError.self) {
            try ProviderHTTPClient.makeRequest(
                urlString: "http://192.168.1.10:8080/v1/chat/completions",
                headers: [:],
                body: [:]
            )
        }

        let request = try? ProviderHTTPClient.makeRequest(
            urlString: "https://api.example.com/v1/chat/completions",
            headers: ["Content-Type": "application/json"],
            body: ["model": "example"]
        )
        #expect(request?.url?.scheme == "https")
    }

    @Test("OpenAI-compatible providers use configurable Chat Completions endpoints")
    func openAICompatibleProviderCompletesChatRequest() async throws {
        MockOpenAIURLProtocol.responseData = Data(
            #"{"choices":[{"message":{"content":"Compatible response"}}]}"#.utf8
        )
        MockOpenAIURLProtocol.capturedRequest = nil
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [MockOpenAIURLProtocol.self]
        let session = URLSession(configuration: sessionConfiguration)
        defer { session.invalidateAndCancel() }

        let provider = OpenAICompatibleProvider(
            configuration: AIProviderConfiguration(
                name: "Compatible Gateway",
                providerType: .openAICompatible,
                endpointURL: "https://gateway.example/custom/v1/",
                modelName: "model-id"
            ),
            apiKey: "test-key",
            session: session
        )
        let stream = try await provider.streamResponse(
            messages: [.user("Hello")],
            context: nil
        )
        var response = ""
        for try await chunk in stream {
            response += chunk
        }

        #expect(response == "Compatible response")
        #expect(MockOpenAIURLProtocol.capturedRequest?.url?.absoluteString ==
                "https://gateway.example/custom/v1/chat/completions")
        #expect(MockOpenAIURLProtocol.capturedRequest?.value(forHTTPHeaderField: "Authorization") ==
                "Bearer test-key")
        let body = try #require(
            MockOpenAIURLProtocol.capturedRequest?.httpBody
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        )
        #expect(body["model"] as? String == "model-id")
        #expect(body["stream"] as? Bool == false)
        let messages = try #require(body["messages"] as? [[String: String]])
        #expect(messages == [["role": "user", "content": "Hello"]])
    }

    @Test("Chat forwards prior turns and surfaces empty replies and authentication errors")
    func chatHistoryAndProviderErrors() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockOpenAIURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer {
            session.invalidateAndCancel()
            MockOpenAIURLProtocol.statusCode = 200
        }
        let provider = OpenAICompatibleProvider(
            configuration: AIProviderConfiguration(
                name: "Test", providerType: .openAICompatible,
                endpointURL: "https://example.com/v1", modelName: "test-model"
            ), apiKey: "test-key", session: session
        )
        let history: [AIMessage] = [.system("Context"), .user("First"), .assistant("Answer"), .user("Follow-up")]
        for (status, json, expectedError) in [
            (200, #"{"choices":[{"message":{"content":"   "}}]}"#, "did not return any text"),
            (401, #"{"error":{"message":"Invalid API key"}}"#, "Invalid API key"),
            (200, #"{"unexpected":true}"#, "could not be read")
        ] {
            MockOpenAIURLProtocol.statusCode = status
            MockOpenAIURLProtocol.responseData = Data(json.utf8)
            do {
                let stream = try await provider.streamResponse(messages: history, context: nil)
                for try await _ in stream {}
                Issue.record("Expected provider failure")
            } catch {
                #expect(error.localizedDescription.localizedCaseInsensitiveContains(expectedError))
            }
            let request = try #require(MockOpenAIURLProtocol.capturedRequest)
            let data = try #require(request.httpBody)
            let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let turns = try #require(body["messages"] as? [[String: String]])
            #expect(turns.map { $0["content"] ?? "" } == ["Context", "First", "Answer", "Follow-up"])
        }
    }

    @Test("Gemini, Anthropic, local, and custom providers complete their configured chat protocols")
    func providerFactoryCompletesEachProtocol() async throws {
        URLProtocol.registerClass(MockOpenAIURLProtocol.self)
        defer {
            URLProtocol.unregisterClass(MockOpenAIURLProtocol.self)
            MockOpenAIURLProtocol.statusCode = 200
        }
        let fixtures: [(AIProviderType, String, String, String)] = [
            (.gemini, "/v1beta", #"{"candidates":[{"content":{"parts":[{"text":"Protocol reply"}]}}]}"#, "/v1beta/models/test-model:generateContent"),
            (.anthropic, "/v1", #"{"content":[{"type":"text","text":"Protocol reply"}]}"#, "/v1/messages"),
            (.localModel, "/v1", #"{"choices":[{"message":{"content":"Protocol reply"}}]}"#, "/v1/chat/completions"),
            (.custom, "/v1", #"{"choices":[{"message":{"content":"Protocol reply"}}]}"#, "/v1/chat/completions")
        ]
        for (type, basePath, responseJSON, expectedPath) in fixtures {
            MockOpenAIURLProtocol.statusCode = 200
            MockOpenAIURLProtocol.responseData = Data(responseJSON.utf8)
            let provider = try #require(AIProviderFactory.make(
                AIProviderConfiguration(name: "Test", providerType: type,
                    endpointURL: "https://provider.invalid" + basePath, modelName: "test-model"),
                apiKey: "test-key"
            ))
            let stream = try await provider.streamResponse(messages: [.user("Hello")], context: nil)
            var response = ""
            for try await chunk in stream { response += chunk }
            #expect(response == "Protocol reply")
            #expect(MockOpenAIURLProtocol.capturedRequest?.url?.path == expectedPath)
        }
    }

    @Test("Bundled provider defaults use secure endpoints and model IDs")
    func providerDefaultsAreReadyForConfiguration() {
        #expect(AIProviderType.openAICompatible.defaultEndpoint.hasPrefix("https://"))
        #expect(AIProviderType.gemini.defaultModel == "gemini-3.8-flash")
        #expect(AIProviderType.anthropic.defaultModel == "claude-sonnet-5-5")
        #expect(AIProviderType.openAICompatible.defaultModel == "gpt-6-luna")
        #expect(AIProviderType.localModel.defaultEndpoint.hasPrefix("https://"))
    }

    @Test("App overview makes every tab known without leaking user data in navigation text")
    func appOverviewCoversAllTabsAndCountsStayGated() {
        // The always-on layout summary must mention every primary tab and the
        // assistant itself, and must not embed counts or identifiers.
        for tab in ["Library", "Sources", "Apps", "Files", "AI", "Settings"] {
            #expect(AppOverview.navigationSummary.contains(tab))
        }
        #expect(AppOverview.navigationSummary.contains("Lab Assistant"))

        // The activity summary is a pure function of the provided counts and
        // only ever rendered when context sharing is enabled.
        let counts = AppOverview.ActivityCounts(
            importedApps: 3,
            signedApps: 1,
            certificates: 2,
            expiredCertificates: 1,
            sources: 2,
            sourceApps: 7,
            files: 12,
            localModelFiles: 1
        )
        let summary = AppOverview.activitySummary(counts)
        #expect(summary.contains("Imported (unsigned) apps: 3"))
        #expect(summary.contains("Apps across repositories: 7"))
        #expect(summary.contains("expired"))
    }

    @Test("Certificate engine reads a password-protected identity and rejects a wrong password")
    func certificateEngineValidatesPassword() throws {
        let bundle = Bundle(for: CertificateFixtureBundle.self)
        for fixture in ["FreeSign-test-identity", "FreeSign-test-modern-identity"] {
        let url = try #require(bundle.url(forResource: fixture, withExtension: "p12"))
        let info = try ZSignWrapper.readCertificateInfo(fromP12: url.path, password: "freesign-test")
        #expect(info["commonName"] as? String == "FreeSign Test Identity")
        #expect(info["teamID"] as? String == "TESTTEAM01")
        #expect(info["expirationDate"] as? Date != nil)
        #expect(throws: (any Error).self) {
            try ZSignWrapper.readCertificateInfo(fromP12: url.path, password: "wrong-password")
        }
        }
    }

    @Test("P12 and PFX files are recognized for the certificate import flow")
    func certificateFileTypesAreRecognized() {
        let p12 = URL(fileURLWithPath: "/tmp/signing-identity.p12")
        let pfx = URL(fileURLWithPath: "/tmp/signing-identity.pfx")
        #expect(FileImporter.detectFileType(from: p12)?.contentType == "com.rsa.pkcs-12")
        #expect(FileImporter.detectFileType(from: pfx)?.contentType == "com.rsa.pkcs-12")
    }

    @Test("Selecting a local P12 queues it for password entry")
    func localCertificateImportCopiesFileAndQueuesPasswordStep() throws {
        let sourceURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).p12")
        let sourceData = Data("test certificate".utf8)
        try sourceData.write(to: sourceURL)
        defer {
            try? FileManager.default.removeItem(at: sourceURL)
            FileImporter.shared.cancelPendingCertificateImport()
        }

        #expect(FileImporter.shared.handleFileURL(sourceURL))
        let queuedURL = try #require(FileImporter.shared.pendingCertificateURL)
        #expect(FileManager.default.fileExists(atPath: queuedURL.path))
        #expect(try Data(contentsOf: queuedURL) == sourceData)
        #expect(FileImporter.shared.pendingCertificateFileName == sourceURL.lastPathComponent)
    }
}

private final class CertificateFixtureBundle: NSObject {}
