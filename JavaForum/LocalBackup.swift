// Self-contained so this app also builds when checked out without its siblings.
// Reusable source: iosProjects/Scripts/Templates/LocalBackup.swift.
import SwiftUI
import UniformTypeIdentifiers

enum LocalBackupError: LocalizedError {
    case invalid, tooLarge, unavailable
    var errorDescription: String? {
        switch self {
        case .invalid: return "备份不属于此应用、格式不兼容或内容损坏。当前数据已保留。"
        case .tooLarge: return "备份过大，未写入。请先减少待备份的内容。"
        case .unavailable: return "当前数据暂时不可写入，请稍后重试。"
        }
    }
}

struct LocalBackup<Payload: Codable>: Codable {
    let application: String
    let version: Int
    let exportedAt: Date
    let content: Payload

    static func encode(_ content: Payload, for id: String) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(Self(application: id, version: 1, exportedAt: .now, content: content))
        guard data.count <= 64 * 1024 * 1024 else { throw LocalBackupError.tooLarge }
        return data
    }

    static func decode(_ data: Data, for id: String) throws -> Self {
        guard data.count <= 64 * 1024 * 1024 else { throw LocalBackupError.tooLarge }
        guard let backup = try? JSONDecoder().decode(Self.self, from: data),
              backup.application == id, backup.version == 1, backup.exportedAt.timeIntervalSince1970.isFinite
        else { throw LocalBackupError.invalid }
        return backup
    }

    static func recoveryURL(for id: String) -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("LocalRestorePoints", isDirectory: true)
            .appendingPathComponent(id + ".json")
    }

    static func saveRestorePoint(_ value: Payload, for id: String) throws {
        let url = recoveryURL(for: id)
        var folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        try encode(value, for: id).write(to: url, options: [.atomic, .completeFileProtection])
    }
}

private enum BackupFileReader {
    nonisolated static func read(_ url: URL) throws -> Data {
        var result: Result<Data, Error>?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { file in
            result = Result {
                let props = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard file.isFileURL, props.isRegularFile == true, props.isSymbolicLink != true,
                      let size = props.fileSize, size > 0 else { throw LocalBackupError.invalid }
                guard size <= 64 * 1024 * 1024 else { throw LocalBackupError.tooLarge }
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: size+1) ?? Data()
                guard data.count == size else { throw LocalBackupError.invalid }
                return data
            }
        }
        if let error { throw error }
        guard let result else { throw LocalBackupError.invalid }
        return try result.get()
    }
}

private struct BackupFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw LocalBackupError.invalid }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct LocalBackupSection<Payload: Codable>: View {
    let app: String
    let explanation: String
    let capture: () throws -> Payload
    let review: (Payload) throws -> String
    let apply: (Payload) throws -> Void

    @State private var exporting = false
    @State private var importing = false
    @State private var reading = false
    @State private var document: BackupFile?
    @State private var staged: LocalBackup<Payload>?
    @State private var summary = ""
    @State private var confirm = false
    @State private var message: String?
    @State private var canUndo = false
    private var recovery: URL { LocalBackup<Payload>.recoveryURL(for: app) }

    var body: some View {
        Section {
            Button {
                do {
                    let current = try capture()
                    _ = try review(current)
                    document = BackupFile(try LocalBackup.encode(current, for: app))
                    exporting = true
                } catch { message = error.localizedDescription }
            } label: { Label("导出本地备份", systemImage: "square.and.arrow.up") }
            Button { importing = true } label: { Label("导入本地备份", systemImage: "square.and.arrow.down") }
            if canUndo {
                Button { Task { await prepare(recovery) } } label: { Label("恢复上次导入前的内容", systemImage: "arrow.uturn.backward") }
            }
            if reading { ProgressView("检查备份…") }
        } header: { Text("本地备份") } footer: { Text(explanation) }
        .disabled(reading)
        .onAppear { canUndo = FileManager.default.fileExists(atPath: recovery.path) }
        .fileExporter(isPresented: $exporting, document: document, contentType: .json,
                      defaultFilename: "\(app)-\(Int(Date.now.timeIntervalSince1970)).json") { result in
            document = nil
            switch result {
            case .success: message = "本地备份已导出。"
            case .failure(let error): report(error)
            }
        }
        .backupCopyImporter(isPresented: $importing, type: .json) { file in
            await prepare(file)
        }
        .confirmationDialog("恢复本地备份？", isPresented: $confirm, titleVisibility: .visible) {
            Button("恢复备份", role: .destructive) {
                guard let incoming = staged else { return }
                defer { staged = nil }
                do {
                    _ = try review(incoming.content)
                    try LocalBackup.saveRestorePoint(capture(), for: app)
                    canUndo = true
                    try apply(incoming.content)
                    message = "恢复完成。已保留上一次导入前的内容。"
                } catch { report(error) }
            }
            Button("取消", role: .cancel) { staged = nil }
        } message: { Text(summary + "\n将替换上述本地数据。确认前不会写入。") }
        .alert("本地备份", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        } message: { Text(message ?? "") }
    }

    private func report(_ error: Error) {
        if (error as? CocoaError)?.code != .userCancelled { message = error.localizedDescription }
    }

    private func prepare(_ file: URL) async {
        guard !reading else { return }
        reading = true
        staged = nil
        defer { reading = false }
        do {
            let data = try await Task.detached(priority: .userInitiated) { try BackupFileReader.read(file) }.value
            let parsed = try LocalBackup<Payload>.decode(data, for: app)
            summary = parsed.exportedAt.formatted() + "\n" + (try review(parsed.content))
            staged = parsed
            confirm = true
        } catch { report(error) }
    }
}
