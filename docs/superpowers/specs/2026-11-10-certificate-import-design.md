# Certificate Import from iOS Files

## Goal

Make importing a `.p12` or `.pfx` identity from the iOS Files picker reliably
hand the selected file to FreeSign and show the certificate-password step. The
reported failure is that the picker opens but remains open after the user taps
the certificate; no password prompt appears.

## Scope

This is the first slice of a larger workspace-hardening effort. It covers the
certificate document-picker selection and handoff only. AI provider settings,
assistant context, general Settings controls, and Files-tab performance remain
separate follow-up slices.

## Design

Keep the existing UIKit `SystemDocumentPicker` and its `asCopy: true` behavior.
For P12/PFX imports, use the existing certificate content-type list
(`com.rsa.pkcs-12`, `com.microsoft.pfx`, filename-extension types, and generic
data fallback) instead of requesting only the generic `.item` type. Keep type
construction tolerant of UTIs that are unavailable on a given iOS version.

When the picker reports a selected URL, preserve the current handoff:

1. Validate that the selected file is a `.p12` or `.pfx`.
2. Copy it into FreeSign's private import storage.
3. Present the existing password-entry sheet after the picker is dismissed.
4. On password submission, validate the identity and add it to the certificate
   list; on invalid input or copy failure, show an actionable error and allow
   retry.

Cancellation remains a non-error. Keep the existing app-storage chooser and
Open-In URL handling as alternate entry points. Do not log certificate
passwords, API keys, or file contents.

## Failure handling

The picker selection callback must be delivered at most once. Empty selections,
picker failures, unsupported extensions, and copy errors must not be silent:
record diagnostics without sensitive content and show the existing user-facing
error path where applicable. Do not report a successful import until the
certificate has passed password validation and been added.

## Verification

- Add focused regression coverage for certificate picker content types and the
  selected-URL-to-password-step handoff, reusing the existing certificate
  fixtures and UI test patterns where practical.
- Run certificate import and related unit/UI tests, including wrong-password,
  cancellation, and retry cases.
- On a physical iPhone, select a `.p12` and `.pfx` from Files (including an
  On My iPhone location), and verify that the picker closes and the password
  prompt appears. Verify successful import with the fixture, visible failure
  for an incorrect password, and cancellation followed by a successful retry.

## Acceptance criteria

- Tapping a supported P12/PFX in the iOS Files picker returns the selected file
  to FreeSign and presents password entry without requiring a second tap.
- The imported certificate appears only after password validation succeeds.
- Wrong passwords, unsupported files, copy failures, and picker failures are
  visible; cancellation remains quiet and retry works.
- Existing app-storage selection and Open-In flows continue to work.
