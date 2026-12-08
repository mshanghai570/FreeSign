# Import, chat, and Files regression checks

Validation on October 5, 2026: all 16 `AIIntegrationTests` passed in an isolated iOS 26.3 simulator. These cover background restoration, provider activation/persistence, chat immediately after adding a provider, every provider transport and its error handling, native certificate metadata/password validation, and the password-first import queue. A native macOS harness also passed a legacy-encrypted P12 and wrong-password rejection using the production bridge method.

The Release device build succeeded. Regenerating its app bundle removed stale XCTest frameworks. `build/FreeSign_Unsigned_AIWorkstation_20261005.ipa` contains four unsigned arm64 binaries and only the OpenSSL embedded framework. ZIP integrity and Payload structure were verified. The builder now regenerates its app output and limits concurrent build tasks by default.

The app launches, and a simulator screenshot confirms all six tabs: Library, Sources, Apps, Files, AI, and Settings. UI automation failed before executing tests with `XCTDaemonErrorDomain Code=18: Timed out waiting for AX loaded notification`. After restarting, its runner aborted before bootstrapping; result recording also failed when disk space filled again. RocketSim's installed CLI cannot run on this Intel Mac. Temporary test build artifacts were removed. Certificate controls and real provider authentication still require the device checklist below. No live provider request was made with user credentials.

AI now has a workstation tab with chat, provider switching/settings, and saved conversations. The first provider activates automatically, and old configurations with no active provider migrate once. Background images are saved atomically before becoming selected and restored from disk on launch. Certificate entry points share the root password/progress presentation and use OpenSSL to validate the identity/private-key match and read real metadata.

The test certificate in `FreeSignTests/Fixtures/FreeSign-test-identity.p12` is a disposable, self-signed identity, with password `freesign-test`. It is not an Apple signing identity and must not be used to sign an application. Unit tests read it through the same native bridge used by certificate import and verify that a wrong password fails.

The UI tests `testCertificateSelectionShowsPasswordAndCanCancelAndRetry` and `testFileLongPressShowsIPAActionSheet` require this certificate and a disposable `FreeSign-test.ipa` in the simulator app's Documents directory. Seed an isolated simulator after `build-for-testing` and installation, then run `test-without-building` with `-parallel-testing-enabled NO` so the tests use that simulator rather than an unseeded clone. Other UI tests need no files. Run the missing-provider chat test with no active AI provider in the test simulator.

Manual device checks:

1. Settings → Manage Certificates → Add Certificate → Import P12 Certificate. Select a P12/PFX in Files. Confirm the password form appears immediately instead of an empty sheet.
2. Cancel, select the file again, and dismiss the password form by swiping. Repeat and submit the correct password. Confirm the certificate appears in the list. Submit a wrong password and verify the failure is visible.
3. Add a provisioning profile to the imported certificate and verify it remains attached after restarting.
4. Tap Settings rows in their empty trailing area, select an appearance option, and toggle a setting. Each should respond on the first tap.
5. In Files, long press an IPA. Confirm Import to App Library, Extract, and Share appear. Import it and check Library → Imported; extract it and check its contents; share it and cancel the share sheet.
6. Configure an AI provider, use Test Connection, then ask a question and a follow-up from a tab's assistant. Confirm the reply, retained chat history, and clear errors when the key/model/endpoint is invalid. Close a chat during a request and reopen it.
7. Set a photo background. Check Files, Library, Sources, Apps, and Settings. Check readability with Increase Contrast and Reduce Transparency, maximum Dynamic Type, and VoiceOver. The file info button and File Actions accessibility action provide alternatives to long pressing.

Provider default model IDs were checked against the published catalogs on October 4, 2026. Saved provider configurations are retained; changes to defaults only affect new configurations. Transport tests use intercepted HTTPS requests and do not consume paid API requests or require user keys.

Validation on October 4, 2026: the unsigned arm64 device build succeeded. Eight portable AI tests passed on macOS using the actual provider/model/context source files: context formatting, Anthropic and Gemini message formatting, HTTPS validation, OpenAI endpoint/authentication/body/reply handling, follow-up history and error handling, factory replies for Gemini/Anthropic/local/custom providers, and default configuration checks. The test interceptor handles URLSession's request-body streams as well as body data.

iOS unit and UI execution were blocked by a full disk and missing simulator data; creating an isolated simulator also failed. Temporary simulator build artifacts from this run were removed. Certificate-engine tests and the UI/device checklist above remain to be run with sufficient disk space or a supported physical device. No live provider request was made with user credentials.
