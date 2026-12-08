# Certificate Import from iOS Files Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make choosing a `.p12` or `.pfx` in the iOS Files picker hand the certificate to FreeSign and show password entry.

**Architecture:** Keep `SystemDocumentPicker` and its existing `asCopy: true` behavior. Route P12/PFX requests through the certificate UTTypes already defined in `CertificatesView`, preserve the app-storage and Open-In entry points, and verify the external picker-to-password handoff with an iOS UI test.

**Tech Stack:** Swift, SwiftUI, UIKit `UIDocumentPickerViewController`, XCTest UI tests, Xcode.

**Spec:** `docs/superpowers/specs/2026-11-10-certificate-import-design.md`

## Global Constraints

- Support `.p12` and `.pfx` identities.
- Preserve the existing UIKit document picker and `asCopy: true` behavior.
- Keep generic `public.data` fallback support and tolerate UTTypes unavailable on an iOS version.
- Cancellation is not an import error.
- Do not log certificate passwords, API keys, or file contents.
- Verify the actual Files picker on an iPhone, including an On My iPhone location.
- This workspace has no Git metadata; do not add commit commands to the implementation steps.

---

### Task 1: Route P12/PFX Imports Through Certificate UTTypes

**Files:**
- Modify: `FreeSign/Views/Certificates/CertificatesView.swift`
- Test: `FreeSignUITests/FreeSignUITests.swift`

**Interfaces:**
- Consumes: `CertificatesView.p12ContentTypes`, `SystemDocumentPicker.shared.present(contentTypes:allowsMultiple:caller:completion:)`, and the existing password sheet driven by `FileImporter.pendingCertificateURL`.
- Produces: P12/PFX requests to `SystemDocumentPicker` that use the existing certificate UTType list while keeping provisioning-profile selection behavior unchanged.

- [ ] **Step 1: Add a UI regression test for selecting a P12 from Files**

Add `testP12SelectionFromFilesOpensPassword` to `FreeSignUITests`. Use the same Settings → Certificates navigation as the existing certificate tests, then choose `Import P12 Certificate`. The fixture must be seeded into the simulator app's Documents folder as documented in `docs/import-and-chat-checks.md`.

The test should navigate the system document picker to **On My iPhone → FreeSign → FreeSign-test-identity.p12**, tap the file, and assert that `Certificate Password` and a secure text field appear. Locate picker rows by accessibility identifier rather than assuming a specific XCUI element subtype:

```swift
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
```

- [ ] **Step 2: Run the new UI test before changing the picker types**

Build the UI-test bundle for the available iPhone 17 simulator:

```bash
xcodebuild build-for-testing \
  -project FreeSign.xcodeproj \
  -scheme FreeSign \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -parallel-testing-enabled NO
```

Seed the isolated simulator's FreeSign Documents folder with
`FreeSignTests/Fixtures/FreeSign-test-identity.p12`, then run only the new test
without rebuilding:

```bash
xcodebuild test-without-building \
  -project FreeSign.xcodeproj \
  -scheme FreeSign \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -parallel-testing-enabled NO \
  -only-testing:FreeSignUITests/FreeSignUITests/testP12SelectionFromFilesOpensPassword
```

Expected: the test reaches the picker and either reproduces the missing
password-sheet handoff or passes on simulator; retain the test in either case
because the reported failure is on a physical iPhone.

- [ ] **Step 3: Pass certificate content types for P12/PFX selections**

In `CertificatesView.openPicker(_:)`, select `p12ContentTypes` when `mode` is
`.p12`; leave the existing `.item` selection for `.mobileprovision` unchanged.
Keep `allowsMultiple: false` and the existing caller string. Do not remove the
generic `.data` entry or force-unwrap UTTypes.

```swift
let contentTypes = mode == .p12 ? p12ContentTypes : [.item]
SystemDocumentPicker.shared.present(
    contentTypes: contentTypes,
    allowsMultiple: false,
    caller: "certificates.\(mode == .p12 ? "p12" : "profile")"
) { result in
    handlePickerResult(result)
}
```

- [ ] **Step 4: Re-run the focused UI regression**

Run the same `xcodebuild test-without-building` command from Step 2 after
seeding the test fixture again if the simulator was reset.

Expected: selecting the P12 dismisses the system picker and displays the
password sheet. The existing `handlePickerResult` and
`FileImporter.prepareCertificateImport(from:)` must continue to copy the file
before the password step.

### Task 2: Verify Password Failure, Retry, and User-Facing Guidance

**Files:**
- Modify: `FreeSignUITests/FreeSignUITests.swift`
- Modify: `docs/import-and-chat-checks.md`

**Interfaces:**
- Consumes: The successful selection and password-entry flow from Task 1, plus the existing `FileImporter.importCertificate(fromLocalURL:password:)` error alert.
- Produces: UI coverage for a visible wrong-password failure followed by a successful retry, and device-check instructions for the real Files picker.

- [ ] **Step 1: Extend the system-picker UI test to cover invalid password and retry**

After the password prompt appears, enter `wrong-password`, tap `Import`, and
assert that the progress sheet displays the "Failed to import certificate"
error. Tap `Done`, assert that the `Certificate Import Failed` alert appears,
and dismiss it. Repeat the Files picker selection, enter the fixture password
`freesign-test`, and assert that `FreeSign Test Identity` appears in the
certificate list.

The fixture is a disposable self-signed test identity, not an Apple signing
identity. Never use it to sign an app.

- [ ] **Step 2: Run the focused success/failure/retry test**

Run:

```bash
xcodebuild test-without-building \
  -project FreeSign.xcodeproj \
  -scheme FreeSign \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -parallel-testing-enabled NO \
  -only-testing:FreeSignUITests/FreeSignUITests/testP12SelectionFromFilesOpensPassword
```

Expected: wrong password produces a visible progress-sheet error and a
dismissible alert without adding a certificate; retrying with `freesign-test`
adds the fixture certificate.

- [ ] **Step 3: Update the manual import checklist**

In `docs/import-and-chat-checks.md`, add the iOS Files picker route and expected
result: select `.p12` and `.pfx` files from On My iPhone, verify the picker
closes and the password sheet opens, then verify correct password, wrong
password, cancellation, and retry. Keep the existing app-storage chooser
instructions as a separate fallback check.

- [ ] **Step 4: Run certificate unit and UI tests**

Run the certificate fixture and file-type unit tests:

```bash
xcodebuild test \
  -project FreeSign.xcodeproj \
  -scheme FreeSign \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -parallel-testing-enabled NO \
  -only-testing:FreeSignTests/AIIntegrationTests \
  -only-testing:FreeSignUITests/FreeSignUITests/testCertificateSelectionShowsPasswordAndCanCancelAndRetry \
  -only-testing:FreeSignUITests/FreeSignUITests/testCertificateImportCompletesAfterPasswordEntry \
  -only-testing:FreeSignUITests/FreeSignUITests/testP12SelectionFromFilesOpensPassword
```

Expected: the password-validation, P12/PFX recognition, and Files-picker
handoff tests pass, and the existing app-storage chooser and password-entry
flows remain usable.

- [ ] **Step 5: Verify the actual iPhone Files provider flow**

On a physical iPhone, import one `.p12` and one `.pfx` from **On My iPhone**.
For each file, confirm the picker closes and password entry appears without a
second tap. Verify a correct password imports the identity, a wrong password
shows a failure, canceling password entry does not import it, and retry works.
Then repeat with a certificate stored in iCloud Drive if available. Record
whether each provider selection, cancellation, and retry succeeds in the
manual checklist.
