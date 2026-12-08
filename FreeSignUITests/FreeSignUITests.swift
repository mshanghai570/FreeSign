//
//  FreeSignUITests.swift
//  FreeSignUITests
//

import XCTest

final class FreeSignUITests: XCTestCase {
    @MainActor
    func testAIWorkstationHasChatAndProviderSettings() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["tab.ai"].tap()
        XCTAssertTrue(app.navigationBars["AI Workstation"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["assistant.input"].firstMatch.exists)
        app.buttons["AI providers and settings"].tap()
        XCTAssertTrue(app.navigationBars["Lab Assistant"].waitForExistence(timeout: 5))
        app.buttons["tab.settings"].tap()
        XCTAssertTrue(app.buttons["settings.manageCertificates"].waitForExistence(timeout: 5))
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<12 {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
    }

    @MainActor
    func testCertificateSelectionShowsPasswordAndCanCancelAndRetry() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["tab.settings"].tap()
        let manage = app.buttons["settings.manageCertificates"]
        reveal(manage, in: app)
        manage.tap()
        // The simulator fixture is a generated test identity, never a user certificate.
        for _ in 0..<2 {
            app.buttons["certificates.add"].tap()
            app.buttons["certificates.importFromAppFiles"].tap()
            let file = app.buttons.containing(.staticText, identifier: "FreeSign-test-identity.p12").firstMatch
            XCTAssertTrue(file.waitForExistence(timeout: 5))
            file.tap()
            XCTAssertTrue(app.secureTextFields.firstMatch.waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["Certificate Password"].exists)
            app.buttons["Cancel"].tap()
            XCTAssertTrue(app.buttons["certificates.add"].waitForExistence(timeout: 5))
        }
    }

    @MainActor
    func testCertificateImportCompletesAfterPasswordEntry() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["tab.settings"].tap()
        let manage = app.buttons["settings.manageCertificates"]
        reveal(manage, in: app)
        manage.tap()
        app.buttons["certificates.add"].tap()
        app.buttons["certificates.importFromAppFiles"].tap()
        let file = app.buttons.containing(.staticText, identifier: "FreeSign-test-identity.p12").firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        file.tap()
        let password = app.secureTextFields.firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        password.tap()
        password.typeText("freesign-test")
        app.buttons["Import"].tap()
        let done = app.buttons["Done"]
        if done.waitForExistence(timeout: 5) { done.tap() }
        XCTAssertTrue(app.staticTexts["FreeSign Test Identity"].waitForExistence(timeout: 15))
    }

    @MainActor
    func testP12SelectionFromFilesOpensPassword() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["tab.settings"].tap()
        let manage = app.buttons["settings.manageCertificates"]
        reveal(manage, in: app)
        manage.tap()
        app.buttons["certificates.add"].tap()
        app.buttons["certificates.importP12"].tap()

        let onMyIPhone = app.descendants(matching: .any)
            .matching(identifier: "On My iPhone").firstMatch
        XCTAssertTrue(onMyIPhone.waitForExistence(timeout: 10))
        onMyIPhone.tap()

        let appFolder = app.descendants(matching: .any)
            .matching(identifier: "FreeSign").firstMatch
        XCTAssertTrue(appFolder.waitForExistence(timeout: 10))
        appFolder.tap()

        let certificate = app.descendants(matching: .any)
            .matching(identifier: "FreeSign-test-identity.p12").firstMatch
        XCTAssertTrue(certificate.waitForExistence(timeout: 10))
        certificate.tap()

        XCTAssertTrue(app.staticTexts["Certificate Password"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.secureTextFields.firstMatch.exists)
    }

    @MainActor
    func testFileLongPressShowsIPAActionSheet() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["tab.files"].tap()
        let file = app.buttons["file.open.FreeSign-test.ipa"]
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        file.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Import to App Library"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Extract"].exists)
        XCTAssertTrue(app.buttons["Share"].exists)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(file.exists)
    }

    @MainActor
    func testAssistantExplainsMissingProviderAndRemainsUsable() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["tab.files"].tap()
        app.buttons["tabAssistant.Files"].tap()
        let input = app.descendants(matching: .any)["assistant.input"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("Help me import a certificate")
        app.buttons["Send assistant message"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'configure and activate an AI provider'")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(input.isEnabled)
        app.buttons["Done"].tap()
    }

    @MainActor
    func testAllPrimaryTabsAndAssistantsAreReachable() throws {
        let app = XCUIApplication()
        app.launch()

        for tabName in ["Library", "Sources", "Apps", "Files", "Settings"] {
            let tab = app.buttons["tab.\(tabName.lowercased())"]
            XCTAssertTrue(tab.waitForExistence(timeout: 10), "\(tabName) tab should exist")
            tab.tap()

            let assistant = app.buttons["tabAssistant.\(tabName)"]
            XCTAssertTrue(
                assistant.waitForExistence(timeout: 5),
                "\(tabName) should expose its tab-aware Lab Assistant"
            )
        }
    }

    @MainActor
    func testSettingsCertificateManagementControlsAreReachable() throws {
        let app = XCUIApplication()
        app.launch()

        let settingsTab = app.buttons["tab.settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 10))
        settingsTab.tap()

        let manageCertificates = app.buttons["settings.manageCertificates"]
        XCTAssertTrue(manageCertificates.waitForExistence(timeout: 5))
        reveal(manageCertificates, in: app)
        manageCertificates.tap()

        app.buttons["certificates.add"].tap()
        let importP12 = app.buttons["certificates.importP12"]
        XCTAssertTrue(
            importP12.waitForExistence(timeout: 5),
            "Certificate management should retain an Import P12 control when opened from Settings"
        )
    }

    @MainActor
    func testSettingsTabDoesNotCrash() throws {
        let app = XCUIApplication()
        app.launch()

        let settingsTab = app.buttons["tab.settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 10), "Settings tab should exist")
        settingsTab.tap()
        XCTAssertTrue(app.buttons["tab.settings"].exists, "App should remain alive after opening Settings")
    }

    @MainActor
    func testSettingsToggleRespondsToTouches() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["tab.settings"].tap()

        let animationsToggle = app.switches["settings.toggle.Smooth Animations"]
        XCTAssertTrue(animationsToggle.waitForExistence(timeout: 5))
        let originalValue = animationsToggle.value as? String
        reveal(animationsToggle, in: app)
        animationsToggle.tap()
        XCTAssertNotEqual(animationsToggle.value as? String, originalValue)
        animationsToggle.tap()
        XCTAssertEqual(animationsToggle.value as? String, originalValue)
    }

    @MainActor
    func testAssistantSettingsContextToggleRespondsToTouches() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["tab.settings"].tap()

        let assistantSettings = app.buttons["settings.labAssistant"]
        XCTAssertTrue(assistantSettings.waitForExistence(timeout: 5))
        reveal(assistantSettings, in: app)
        assistantSettings.tap()

        let contextToggle = app.switches["assistant.shareContext"]
        XCTAssertTrue(contextToggle.waitForExistence(timeout: 5))
        let originalValue = contextToggle.value as? String
        contextToggle.tap()
        XCTAssertNotEqual(contextToggle.value as? String, originalValue)
        contextToggle.tap()
        XCTAssertEqual(contextToggle.value as? String, originalValue)
    }
}
