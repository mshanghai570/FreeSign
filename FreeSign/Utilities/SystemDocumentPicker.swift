import UIKit
import UniformTypeIdentifiers

// MARK: - SystemDocumentPicker

/// Presents the system document picker from the UIKit layer instead of SwiftUI's
/// `.fileImporter`.
///
/// Why this exists: FreeSign's SwiftUI picker was recording "presentation
/// requested" and then nothing — no selection callback, no cancellation, and
/// therefore no error to report. A document picker is a remote-view-controller
/// presentation, and SwiftUI can drop it silently when it is stacked with other
/// presentation modifiers on the same view. Presenting from the window's
/// top-most view controller takes SwiftUI's presentation stacking out of the
/// path, and every stage below is written to the import diagnostics trail so a
/// silent failure is impossible to miss next time.
///
/// `asCopy: true` is deliberate: the picker places a copy in the app's temp
/// directory, so the file is readable without a security-scoped bookmark.
@MainActor
final class SystemDocumentPicker: NSObject, UIDocumentPickerDelegate {
    static let shared = SystemDocumentPicker()

    private var completion: ((Result<[URL], Error>) -> Void)?
    private weak var activePicker: UIDocumentPickerViewController?
    private var isPresenting = false

    private override init() { super.init() }

    /// Presents the picker. `completion` is always called exactly once, on the
    /// main actor, with either the chosen URLs or a cancellation error.
    func present(
        contentTypes: [UTType] = [.item],
        allowsMultiple: Bool = false,
        caller: String,
        completion: @escaping (Result<[URL], Error>) -> Void
    ) {
        ImportDiagnostics.shared.log(
            "picker: present requested",
            "caller=\(caller) types=\(contentTypes.map(\.identifier).joined(separator: ",")) "
            + "multiple=\(allowsMultiple)"
        )

        guard !isPresenting else {
            ImportDiagnostics.shared.noteFailure(
                "picker: already presenting",
                "caller=\(caller) — a picker from an earlier tap is still open."
            )
            completion(.failure(Self.cancelledError()))
            return
        }

        guard let host = Self.topViewController() else {
            ImportDiagnostics.shared.noteFailure(
                "picker: no view controller to present from",
                "caller=\(caller) — the app window could not be located."
            )
            completion(.failure(Self.noWindowError()))
            return
        }

        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: contentTypes,
            asCopy: true
        )
        picker.delegate = self
        picker.allowsMultipleSelection = allowsMultiple
        picker.shouldShowFileExtensions = true

        self.completion = completion
        self.activePicker = picker
        self.isPresenting = true

        ImportDiagnostics.shared.logCheck("picker: presenting", "host=\(type(of: host))")

        // Self-diagnosing watchdog. The previous build's failure looked like
        // "requested" with no follow-up entry, which is indistinguishable from a
        // log that simply never recorded an error. Two seconds after the request,
        // the picker either has a window (it is on screen) or it does not — and
        // if it does not, that is recorded as an explicit failure.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.isPresenting, self.activePicker === picker else { return }
            let onScreen = picker.viewIfLoaded?.window != nil
            if onScreen {
                ImportDiagnostics.shared.logCheck(
                    "picker: confirmed on screen",
                    "caller=\(caller) (2s after request)"
                )
            } else {
                ImportDiagnostics.shared.noteFailure(
                    "picker: requested but never appeared",
                    "caller=\(caller) — 2s after the request the picker has no window. "
                    + "hostPresented=\(Self.topViewController()?.presentedViewController != nil)"
                )
                self.deliver(.failure(Self.noWindowError()), from: picker)
            }
        }

        host.present(picker, animated: true) { [weak self] in
            // This block running is proof the picker actually reached the screen,
            // which is the fact the previous build could not establish.
            guard let self else { return }
            ImportDiagnostics.shared.logSuccess(
                "picker: presented",
                "caller=\(caller) visible=\(self.activePicker?.viewIfLoaded?.window != nil)"
            )
        }
    }

    // MARK: - UIDocumentPickerDelegate

    func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        ImportDiagnostics.shared.log(
            "picker: didPickDocumentsAt",
            "count=\(urls.count) names=\(urls.map(\.lastPathComponent).joined(separator: ","))"
        )
        deliver(.success(urls), from: controller)
    }

    /// Legacy single-selection callback. Not invoked for
    /// `forOpeningContentTypes:` initialisers, but implemented so an OS change
    /// cannot leave a selection unhandled.
    func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentAt url: URL
    ) {
        ImportDiagnostics.shared.log("picker: didPickDocumentAt (legacy)", "name=\(url.lastPathComponent)")
        deliver(.success([url]), from: controller)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        ImportDiagnostics.shared.logCheck("picker: cancelled by user", "no file chosen (not an app error)")
        deliver(.failure(Self.cancelledError()), from: controller)
    }

    // MARK: - Delivery

    /// Waits for the picker to finish dismissing before handing the result back,
    /// so a caller that presents its own sheet in response cannot race the
    /// dismissal animation.
    private func deliver(_ result: Result<[URL], Error>, from controller: UIViewController) {
        guard let pending = completion else { return }
        completion = nil
        activePicker = nil

        let finish = { [weak self] in
            guard let self else { return }
            self.isPresenting = false
            DispatchQueue.main.async {
                ImportDiagnostics.shared.logCheck(
                    "picker: delivering result",
                    "isPresenting=\(self.isPresenting) hostPresented=\(Self.topViewController()?.presentedViewController != nil)"
                )
                pending(result)
            }
        }

        if let transition = controller.transitionCoordinator, controller.isBeingDismissed {
            transition.animate(alongsideTransition: nil) { _ in finish() }
        } else if controller.presentingViewController != nil {
            controller.dismiss(animated: true, completion: finish)
        } else {
            finish()
        }
    }

    // MARK: - Host lookup

    /// The top-most view controller of the app's active window scene.
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }

        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first

        guard var top = window?.rootViewController else { return nil }
        while let presented = top.presentedViewController {
            top = presented
        }
        if let nav = top as? UINavigationController {
            return nav.visibleViewController ?? nav
        }
        if let tab = top as? UITabBarController {
            return tab.selectedViewController ?? tab
        }
        return top
    }

    private static func cancelledError() -> NSError {
        NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
    }

    private static func noWindowError() -> NSError {
        NSError(
            domain: "com.freesign.app.documentpicker",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "FreeSign could not find its app window to present the file picker."]
        )
    }
}
