import Foundation
import Testing
@testable import FreeSign

struct SourcePasteParsingTests {

    @Test("Bulk paste accepts plain URLs, deb lines, JSON URL lists, and AltStore sources together")
    func bulkPasteParsing() {
        let text = """
        https://a.example/apps.json
        deb https://b.example.com ./
        {"sources":["https://c.example/apps.json","https://d.example/pack.deb"]}
        {"name":"Test Source","identifier":"com.test.source","apps":[{"name":"Test App","bundleIdentifier":"com.test.app","versions":[{"version":"1.0","downloadURL":"https://cdn.test/app.ipa"}]}]}
        """

        let entries = SourceFetcher.parsePastedRepositories(from: text)

        let urls = entries.compactMap { entry -> String? in
            if case .repositoryURL(let url) = entry.kind { return url }
            return nil
        }
        let inline = entries.filter { $0.isInlineSource }

        // The .deb package link inside the JSON must not become a repository URL.
        #expect(urls == [
            "https://a.example/apps.json",
            "https://b.example.com",
            "https://c.example/apps.json"
        ])
        #expect(inline.count == 1)
        #expect(inline[0].isInlineSource)
        if case .inlineSource(_, let name) = inline[0].kind {
            #expect(name == "Test Source")
        } else {
            Issue.record("Expected an inline source entry")
        }
    }

    @Test("JSON array of multiple source definitions becomes one inline entry per source")
    func bulkAltStoreArray() {
        let text = """
        [
          {"name":"Source A","apps":[{"name":"A","downloadURL":"https://a.example/app-a.ipa"}]},
          {"name":"Source B","apps":[{"name":"B","downloadURL":"https://b.example/app-b.ipa"}]}
        ]
        """

        let entries = SourceFetcher.parsePastedRepositories(from: text)
        #expect(entries.count == 2)

        let names = entries.compactMap { entry -> String? in
            if case .inlineSource(_, let name) = entry.kind { return name }
            return nil
        }
        #expect(names == ["Source A", "Source B"])
    }

    @Test("Legacy plain app array is added inline as a single parsed source")
    func legacyAppArrayParsesIntoSource() async throws {
        let text = """
        [
          {"name":"App One","bundleIdentifier":"com.x.one","version":"1.0","downloadURL":"https://cdn.example/one.ipa"},
          {"name":"App Two","bundleIdentifier":"com.x.two","version":"2.0","downloadURL":"https://cdn.example/two.ipa"}
        ]
        """

        let entries = SourceFetcher.parsePastedRepositories(from: text)
        #expect(entries.count == 1)
        #expect(entries[0].isInlineSource)

        guard case .inlineSource(let json, let name) = entries[0].kind else {
            Issue.record("Expected an inline source entry")
            return
        }
        #expect(name == "Pasted App List")

        let source = try await SourceFetcher.shared.parsePastedSource(
            jsonText: json,
            sourceURL: SourceFetcher.inlineSourceURL(id: entries[0].id)
        )
        #expect(source.apps.count == 2)
        #expect(source.apps[0].downloadURL == "https://cdn.example/one.ipa")
        #expect(source.isInlineSource)
    }

    @Test("parsePastedSource builds a named source from AltStore JSON without network access")
    func inlineParseBuildsSource() async throws {
        let json = """
        {"name":"My Source","iconURL":"https://cdn.example/icon.png","apps":[{"name":"App","bundleIdentifier":"com.app.x","version":"2.0","downloadURL":"https://cdn/x.ipa"}]}
        """
        let pseudoURL = SourceFetcher.inlineSourceURL(id: UUID())

        let source = try await SourceFetcher.shared.parsePastedSource(
            jsonText: json,
            sourceURL: pseudoURL
        )

        #expect(source.name == "My Source")
        #expect(source.url == pseudoURL)
        #expect(source.iconURL == "https://cdn.example/icon.png")
        #expect(source.apps.count == 1)
        #expect(source.apps[0].bundleID == "com.app.x")
        #expect(source.isInlineSource)
    }

    @Test("Package files are never treated as repository URLs")
    func packageURLsAreFiltered() {
        #expect(SourceFetcher.isLikelyPackageURL("https://cdn.example/app.ipa"))
        #expect(SourceFetcher.isLikelyPackageURL("https://repo.example/pool/app.deb?token=1"))
        #expect(SourceFetcher.isLikelyPackageURL("https://mirror.example/dist/app-1.0.tar.gz"))
        #expect(!SourceFetcher.isLikelyPackageURL("https://repo.example/apps.json"))
        #expect(!SourceFetcher.isLikelyPackageURL("https://repo.example/"))
    }

    @Test("Inline source URLs use a stable pseudo scheme that refresh code can skip")
    func inlineURLScheme() {
        let pseudo = SourceFetcher.inlineSourceURL(id: UUID())
        #expect(pseudo.hasPrefix("inline://"))
        #expect(URL(string: pseudo)?.scheme == "inline")
        #expect(pseudo != SourceFetcher.inlineSourceURL(id: UUID()))
    }
}