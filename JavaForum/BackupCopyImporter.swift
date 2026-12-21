// Synced from iosProjects/Scripts/Templates/BackupCopyImporter.swift.
// Keep each app independently buildable, including its embedded Swift package.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension View {
    /// The reader must finish consuming the private copy before returning.
    func backupCopyImporter(isPresented: Binding<Bool>, type: UTType,
                            read: @escaping @MainActor (URL) async -> Void) -> some View {
        modifier(BackupCopyImporter(isPresented: isPresented, types: [type]) { urls in
            if let url = urls.first { await read(url) }
        })
    }
}

struct BackupCopyImporter: ViewModifier {
    @Binding var isPresented: Bool
    let types: [UTType]
    var multiple = false
    let read: @MainActor ([URL]) async -> Void

    @State private var selection: [URL] = []
    @State private var dismissed = true
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented, onDismiss: { dismissed = true }) {
                CopyPicker(types: types, multiple: multiple) { urls in
                    selection = urls
                    isPresented = false
                }
                .onAppear { dismissed = false }
                .ignoresSafeArea()
            }
            // The delegate and SwiftUI dismissal may arrive in either order.
            // Present the preview or confirmation only after the sheet is gone.
            .onChange(of: dismissed ? selection : []) { _, urls in
                guard !urls.isEmpty else { return }
                selection = []
                Task {
                    defer { urls.forEach(PickerCopy.removeTemporaryFile) }
                    do {
                        for url in urls { try PickerCopy.validate(url) }
                        await read(urls)
                    } catch {
                        self.error = "无法读取所选文件。请重新选择本地文件。"
                    }
                }
            }
            .alert("导入失败", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(error ?? "") }
    }
}

private struct CopyPicker: UIViewControllerRepresentable {
    let types: [UTType]
    let multiple: Bool
    let finish: @MainActor ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = multiple
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    @MainActor final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private var finish: (@MainActor ([URL]) -> Void)?

        init(_ finish: @escaping @MainActor ([URL]) -> Void) { self.finish = finish }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            complete(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { complete([]) }

        private func complete(_ urls: [URL]) {
            let action = finish
            finish = nil
            action?(urls)
        }
    }
}

enum PickerCopy {
    nonisolated static func validate(_ url: URL) throws {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular else { throw CocoaError(.fileReadInvalidFileName) }
    }

    // Never remove a source, shared inbox, restore point or enclosing directory.
    nonisolated static func removeTemporaryFile(_ url: URL) {
        let files = FileManager.default
        var relation: FileManager.URLRelationship = .other
        do {
            try validate(url)
            try files.getRelationship(&relation, ofDirectoryAt: files.temporaryDirectory,
                                      toItemAt: url.resolvingSymlinksInPath())
            if relation == .contains { try files.removeItem(at: url) }
        } catch { /* iOS can reclaim remaining temporary copies. */ }
    }
}
