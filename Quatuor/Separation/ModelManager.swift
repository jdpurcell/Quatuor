import CryptoKit
import Foundation
import Observation

nonisolated struct ModelDownloadProgress: Sendable {
    let fileIndex: Int
    let fileCount: Int
    var bytesReceived: Int64 = 0
    var totalBytes: Int64? = nil

    var fraction: Double? {
        guard let totalBytes, totalBytes > 0 else { return nil }
        return min(1, max(0, Double(bytesReceived) / Double(totalBytes)))
    }
}

nonisolated enum SeparationModel: String, CaseIterable {
    case small, large

    struct File {
        let name: String
        let size: Int
        let sha256: String
    }

    var name: String { self == .small ? "Stem Fission Small" : "Stem Fission Large" }
    var folder: String { "stems-fission-\(rawValue)-float16" }
    var files: [File] {
        switch self {
        case .small:
            [
                File(name: "separator.aimodel/main.mlirb", size: 891_978_439,
                     sha256: "28ca4b2ef3b5c0436f42fc1fc2ecdd934b0a1ce0d5f591d2afa12892c6fd8084"),
            ]
        case .large:
            [
                File(name: "bass.aimodel/main.mlirb", size: 163_982_675,
                     sha256: "6f4d3df161c1797a33e63e03a9b0406f17397c61d2dbf3bbf35061eda47b38f5"),
                File(name: "drums.aimodel/main.mlirb", size: 163_982_680,
                     sha256: "c08369a484606ec172640b82134e54d2e09c12b2264fe00d2c3cfc581c69b78c"),
                File(name: "encoder.aimodel/main.mlirb", size: 1_679_493_360,
                     sha256: "b0a96c4eb21c8644e78934b2e25f452f9795ed3bac27788f492def81853e2139"),
                File(name: "vocals.aimodel/main.mlirb", size: 163_982_653,
                     sha256: "9c873525ceee2bfdbfeacff68dda16e6035fb0a79d367b1704896bf487284248"),
            ]
        }
    }

    var size: Int { files.reduce(0) { $0 + $1.size } }
    func supported(memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Bool {
        self == .small || memory >= 16 * 1024 * 1024 * 1024
    }

    var requirement: String {
        let gb = Int(ProcessInfo.processInfo.physicalMemory >> 30)
        return String(localized: "Ce modèle nécessite 16 Go de mémoire unifiée. Ce Mac dispose de \(gb) Go.")
    }
}

@MainActor @Observable
final class ModelManager {
    static let shared = ModelManager()
    private static let revision = "259647a2626b0cb7b11578d64ca9b676a3cdb8e0"
    let root: URL
    private(set) var installed: [SeparationModel: Int] = [:]
    private(set) var progress: [SeparationModel: ModelDownloadProgress] = [:]
    private var tasks: [SeparationModel: Task<Void, Error>] = [:]
    var inUse: SeparationModel?
    var selected: SeparationModel {
        didSet { UserDefaults.standard.set(selected.rawValue, forKey: "separationModel") }
    }

    init(applicationSupport: URL = .applicationSupportDirectory) {
        root = applicationSupport.appending(path: "Quatuor/Models", directoryHint: .isDirectory)
        selected = SeparationModel(rawValue: UserDefaults.standard.string(forKey: "separationModel") ?? "") ?? .small
        refresh()
    }

    func directory(_ model: SeparationModel) -> URL {
        root.appending(path: model.folder, directoryHint: .isDirectory)
    }

    func refresh() {
        for model in SeparationModel.allCases {
            let complete = model.files.allSatisfy { file in
                let url = directory(model).appending(path: file.name)
                return (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == file.size
            }
            installed[model] = complete ? model.size : nil
        }
    }

    func uninstall(_ model: SeparationModel) throws {
        guard inUse != model, tasks[model] == nil else { return }
        try FileManager.default.removeItem(at: directory(model))
        refresh()
    }

    func cancel(_ model: SeparationModel) {
        tasks[model]?.cancel()
    }

    func install(_ model: SeparationModel) async throws {
        guard model.supported() else { throw CocoaError(.featureUnsupported) }
        if let task = tasks[model] { return try await task.value }
        refresh()
        guard installed[model] == nil else { return }
        progress[model] = ModelDownloadProgress(fileIndex: 1, fileCount: model.files.count)
        let task = Task {
            defer {
                tasks[model] = nil
                progress[model] = nil
                refresh()
            }
            do {
                try await download(model)
            } catch {
                try Task.checkCancellation()
                throw error
            }
        }
        tasks[model] = task
        try await task.value
    }

    private func download(_ model: SeparationModel) async throws {
        let fm = FileManager.default
        var staging = root.appending(path: ".install-\(model.rawValue)", directoryHint: .isDirectory)
        if fm.fileExists(atPath: staging.path) { try fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try staging.setResourceValues(values)
        let base = URL(string: "https://huggingface.co/arraypress/stems-fission/resolve/\(Self.revision)/\(model.folder)/")!
        let files = model.files
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let destination = staging.appending(path: file.name)
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            progress[model] = ModelDownloadProgress(fileIndex: index + 1, fileCount: files.count)
            try await Self.download(from: base.appending(path: file.name), to: destination, file: file,
                                    fileIndex: index + 1, fileCount: files.count) { update in
                Task { @MainActor in
                    guard self.progress[model]?.fileIndex == update.fileIndex else { return }
                    self.progress[model] = update
                }
            }
        }
        try Task.checkCancellation()
        let target = directory(model)
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.moveItem(at: staging, to: target)
    }

    nonisolated static func download(
        from url: URL, to destination: URL, file: SeparationModel.File,
        fileIndex: Int, fileCount: Int,
        progress: @escaping @Sendable (ModelDownloadProgress) -> Void
    ) async throws {
        let session = URLSession(configuration: .ephemeral)
        let task = session.downloadTask(with: url)
        defer { session.finishTasksAndInvalidate() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                task.delegate = DownloadDelegate(fileIndex: fileIndex, fileCount: fileCount, progress: progress,
                                                 destination: destination, file: file) { result in
                    continuation.resume(with: result)
                }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }
}

// URLSession serializes its delegate callbacks; the lock additionally guarantees a single completion.
nonisolated final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let fileIndex: Int
    let fileCount: Int
    let progress: @Sendable (ModelDownloadProgress) -> Void

    private let file: SeparationModel.File?
    private let destination: URL?
    private let completion: @Sendable (Result<Void, any Swift.Error>) -> Void
    private let lock = NSLock()
    private var finished = false

    init(fileIndex: Int, fileCount: Int, progress: @escaping @Sendable (ModelDownloadProgress) -> Void,
         destination: URL? = nil, file: SeparationModel.File? = nil,
         completion: @escaping @Sendable (Result<Void, any Swift.Error>) -> Void = { _ in }) {
        self.fileIndex = fileIndex
        self.fileCount = fileCount
        self.progress = progress
        self.file = file
        self.destination = destination
        self.completion = completion
    }

    private func finish(_ result: Result<Void, any Swift.Error>) {
        lock.lock()
        let shouldComplete = !finished
        finished = true
        lock.unlock()
        if shouldComplete { completion(result) }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        progress(ModelDownloadProgress(fileIndex: fileIndex, fileCount: fileCount,
                                       bytesReceived: totalBytesWritten,
                                       totalBytes: totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            guard let http = downloadTask.response as? HTTPURLResponse, http.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            guard let destination, let file else { throw URLError(.cannotCreateFile) }
            guard try location.resourceValues(forKeys: [.fileSizeKey]).fileSize == file.size else {
                throw URLError(.cannotDecodeContentData)
            }
            let data = try Data(contentsOf: location, options: .alwaysMapped)
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard hash == file.sha256 else { throw URLError(.cannotDecodeContentData) }
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success(()))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Swift.Error)?) {
        if let error { finish(.failure(error)) }
    }
}
