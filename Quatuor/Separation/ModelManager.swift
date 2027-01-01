import Foundation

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

@MainActor
final class ModelManager {
    static let shared = ModelManager()

    private static let revision = "259647a2626b0cb7b11578d64ca9b676a3cdb8e0"
    private static let modelName = "stems-fission-small"
    private static let files = [
        (name: "encoder.safetensors", size: 806_313_000),
        (name: "separator.safetensors", size: 80_852_200)
    ]

    let modelDirectory: URL

    init(applicationSupport: URL = .applicationSupportDirectory) {
        modelDirectory = applicationSupport.appending(path: "Quatuor/Models/\(Self.modelName)", directoryHint: .isDirectory)
    }

    var isModelDownloaded: Bool {
        Self.files.allSatisfy { file in
            let url = modelDirectory.appending(path: file.name)
            return (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == file.size
        }
    }

    func ensureModel(progress: @escaping @Sendable (ModelDownloadProgress) -> Void) async throws {
        if isModelDownloaded { return }
        let fm = FileManager.default
        var folder = modelDirectory
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)

        let base = URL(string: "https://huggingface.co/arraypress/stems-fission/resolve/\(Self.revision)/")!
        for (index, file) in Self.files.enumerated() {
            let url = base.appending(path: "\(Self.modelName)/\(file.name)")
            let destination = folder.appending(path: file.name)
            if fm.fileExists(atPath: destination.path) {
                if try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize == file.size { continue }
                try fm.removeItem(at: destination)
            }

            progress(ModelDownloadProgress(fileIndex: index + 1, fileCount: Self.files.count))
            try await Self.download(from: url, to: destination, expectedSize: file.size, fileIndex: index + 1,
                                    fileCount: Self.files.count, progress: progress)
        }
    }

    nonisolated static func download(
        from url: URL,
        to destination: URL,
        expectedSize: Int,
        fileIndex: Int,
        fileCount: Int,
        progress: @escaping @Sendable (ModelDownloadProgress) -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            let delegate = DownloadDelegate(fileIndex: fileIndex, fileCount: fileCount, progress: progress,
                                            destination: destination, expectedSize: expectedSize) { result in
                continuation.resume(with: result)
            }
            let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
            // The async download convenience API can suppress download progress callbacks.
            // Use the delegate-driven task and move its temporary file inside the callback.
            session.downloadTask(with: url).resume()
        }
    }
}

// URLSession serializes its delegate callbacks; the lock additionally guarantees a single completion.
nonisolated final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let fileIndex: Int
    let fileCount: Int
    let progress: @Sendable (ModelDownloadProgress) -> Void

    private let expectedSize: Int?
    private let destination: URL?
    private let completion: @Sendable (Result<Void, any Swift.Error>) -> Void
    private let lock = NSLock()
    private var finished = false

    init(fileIndex: Int, fileCount: Int, progress: @escaping @Sendable (ModelDownloadProgress) -> Void,
         destination: URL? = nil, expectedSize: Int? = nil,
         completion: @escaping @Sendable (Result<Void, any Swift.Error>) -> Void = { _ in }) {
        self.fileIndex = fileIndex
        self.fileCount = fileCount
        self.progress = progress
        self.expectedSize = expectedSize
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
            guard let destination else { throw URLError(.cannotCreateFile) }
            guard try location.resourceValues(forKeys: [.fileSizeKey]).fileSize == expectedSize else {
                throw URLError(.cannotDecodeContentData)
            }
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success(()))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Swift.Error)?) {
        if let error { finish(.failure(error)) }
        session.finishTasksAndInvalidate()
    }

}
