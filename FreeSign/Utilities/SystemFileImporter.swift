import SwiftUI
import UniformTypeIdentifiers

// MARK: - systemFileImporter

/// Drop-in replacement for SwiftUI's `.fileImporter` that presents the system
/// document picker from UIKit instead (see `SystemDocumentPicker`).
///
/// The SwiftUI modifier sets its `isPresented` binding and then stops: the
/// picker never reaches the screen and the completion never runs, so there is
/// no callback and no error to report. Every `.fileImporter` in FreeSign was
/// affected, which is why imports "did nothing" across the app. The API here is
/// intentionally identical, so call sites only change the modifier name.
///
/// The binding is reset immediately before the picker is presented, which keeps
/// the caller's `@State` honest even though SwiftUI is no longer presenting.
extension View {
    func systemFileImporter(
        isPresented: Binding<Bool>,
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool = false,
        caller: String = #fileID,
        onCompletion: @escaping (Result<[URL], Error>) -> Void
    ) -> some View {
        modifier(
            SystemFileImporterModifier(
                isPresented: isPresented,
                contentTypes: allowedContentTypes,
                allowsMultipleSelection: allowsMultipleSelection,
                caller: caller,
                onCompletion: onCompletion
            )
        )
    }
}

private struct SystemFileImporterModifier: ViewModifier {
    @Binding var isPresented: Bool
    let contentTypes: [UTType]
    let allowsMultipleSelection: Bool
    let caller: String
    let onCompletion: (Result<[URL], Error>) -> Void

    func body(content: Content) -> some View {
        content.onChange(of: isPresented) { _, presented in
            guard presented else { return }
            isPresented = false

            let source = caller.split(separator: "/").last.map(String.init) ?? caller
            SystemDocumentPicker.shared.present(
                contentTypes: contentTypes,
                allowsMultiple: allowsMultipleSelection,
                caller: source
            ) { result in
                onCompletion(result)
            }
        }
    }
}
