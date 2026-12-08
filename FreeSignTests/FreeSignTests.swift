//
//  FreeSignTests.swift
//  FreeSignTests
//
//  Created by Michael Shingara on 7/30/26.
//

import Testing
@testable import FreeSign

/// Builds a ProvisioningProfile by running synthetic .mobileprovision plist
/// content through the real parser, so both the parser and the downstream
/// bundle-ID coverage logic are exercised together.
private func makeProfile(applicationIdentifier: String?) throws -> ProvisioningProfile {
    let entitlements: String
    if let applicationIdentifier {
        entitlements = "<key>Entitlements</key><dict><key>application-identifier</key>"
            + "<string>\(applicationIdentifier)</string></dict>"
    } else {
        entitlements = ""
    }

    let plist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>Name</key>
        <string>iOS Team Provisioning Profile</string>
        <key>TeamIdentifier</key>
        <array>
            <string>ABCD123456</string>
        </array>
        <key>ExpirationDate</key>
        <date>2099-01-01T00:00:00Z</date>
        \(entitlements)
    </dict>
    </plist>
    """

    return try ProvisioningProfileParser.parse(data: Data(plist.utf8), path: "/tmp/test.mobileprovision")
}

struct FreeSignTests {

    // MARK: - Provisioning profile parsing

    @Test func profileParserStripsTeamPrefixFromApplicationIdentifier() throws {
        let profile = try makeProfile(applicationIdentifier: "ABCD123456.com.example.app")
        #expect(profile.bundleID == "com.example.app")
        #expect(profile.teamID == "ABCD123456")
        #expect(profile.name == "iOS Team Provisioning Profile")
        #expect(!profile.isExpired)
    }

    @Test func profileParserHandlesMissingEntitlementsAsGlobalWildcard() throws {
        let profile = try makeProfile(applicationIdentifier: nil)
        #expect(profile.bundleID == "*")
        #expect(profile.isWildcard)
    }

    // MARK: - Bundle-ID coverage matching

    @Test func profileMatchesExactBundleID() throws {
        let profile = try makeProfile(applicationIdentifier: "ABCD123456.com.example.app")
        #expect(profile.matches(bundleID: "com.example.app"))
        #expect(!profile.matches(bundleID: "com.other.app"))
        // An exact profile does not cover nested identifiers either.
        #expect(!profile.matches(bundleID: "com.example.app.extension"))
    }

    @Test func profileMatchesWildcardSuffix() throws {
        let profile = try makeProfile(applicationIdentifier: "ABCD123456.com.example.*")
        #expect(profile.matches(bundleID: "com.example.app"))
        #expect(profile.matches(bundleID: "com.example.tool.extension"))
        #expect(!profile.matches(bundleID: "com.other.app"))
        // The wildcard requires at least one segment after the prefix.
        #expect(!profile.matches(bundleID: "com.example"))
    }

    @Test func profileMatchesGlobalWildcard() throws {
        let profile = try makeProfile(applicationIdentifier: "ABCD123456.*")
        #expect(profile.isWildcard)
        #expect(profile.matches(bundleID: "anything.goes.here"))
    }

    @Test func profileWithoutEntitlementsCoversAnyBundleID() throws {
        let profile = try makeProfile(applicationIdentifier: nil)
        #expect(profile.matches(bundleID: "com.anything.app"))
    }

    // MARK: - Signed output filename sanitization

    @Test func sanitizedFileNameReplacesInvalidCharacters() {
        #expect(SigningManager.sanitizedFileName("My/App:Name") == "My_App_Name")
        #expect(SigningManager.sanitizedFileName("Normal App") == "Normal App")
    }

    @Test func sanitizedFileNameFallsBackWhenEmpty() {
        #expect(SigningManager.sanitizedFileName("   ") == "SignedApp")
        #expect(SigningManager.sanitizedFileName("") == "SignedApp")
    }
}
