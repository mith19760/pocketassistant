import Foundation
import Combine

struct GemmaVariant: Identifiable, Hashable {
    let id: String          // Hugging Face repo id
    let title: String
    let approxSize: String
    let note: String
}

enum GemmaCatalog {
    /// The 4-bit build that mlx-swift-lm lists in its own model registry.
    static let standard = GemmaVariant(
        id: "mlx-community/gemma-4-e2b-it-4bit",
        title: "Gemma 4 E2B · 4-bit (recommended)",
        approxSize: "3.6 GB",
        note: "Smaller, so it is more likely to fit in iPhone memory.")

    /// Quantization-aware-trained 4-bit build: better quality, but 0.8 GB bigger.
    static let qat = GemmaVariant(
        id: "mlx-community/gemma-4-E2B-it-qat-4bit",
        title: "Gemma 4 E2B · QAT 4-bit",
        approxSize: "4.3 GB",
        note: "Slightly better answers, but bigger. May not fit in memory on some phones.")

    static let all = [standard, qat]

    static func variant(id: String) -> GemmaVariant {
        all.first { $0.id == id } ?? standard
    }
}

/// Downloads the offline model from Hugging Face into Application Support
/// (excluded from iCloud backup). Shows progress; can cancel and delete.
@MainActor
final class ModelDownloader: ObservableObject {
    enum Status: Equatable {
        case notDownloaded
        case downloading
        case downloaded
        case failed(String)
    }

    @Published private(set) var status: Status = .notDownloaded
    @Published private(set) var bytesDone: Int64 = 0
    @Published private(set) var bytesTotal: Int64 = 0

    private let settings: AppSettings
    private var task: Task<Void, Never>?
    private let fetcher = FileFetcher()
    private var cancellable: AnyCancellable?

    var variant: GemmaVariant { GemmaCatalog.variant(id: settings.gemmaModelID) }
    var progress: Double { bytesTotal > 0 ? Double(bytesDone) / Double(bytesTotal) : 0 }
    var modelFolder: URL { Self.folder(for: variant) }
    var isDownloaded: Bool { Self.isComplete(variant) }

    init(settings: AppSettings) {
        self.settings = settings
        refresh()
        cancellable = settings.$gemmaModelID.dropFirst().sink { [weak self] newID in
            guard let self else { return }
            if self.status != .downloading {
                self.status = Self.isComplete(GemmaCatalog.variant(id: newID)) ? .downloaded : .notDownloaded
            }
        }
    }

    static var rootFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Models", isDirectory: true)
    }

    static func folder(for variant: GemmaVariant) -> URL {
        rootFolder.appendingPathComponent(variant.id.replacingOccurrences(of: "/", with: "__"), isDirectory: true)
    }

    static func isComplete(_ variant: GemmaVariant) -> Bool {
        FileManager.default.fileExists(atPath: folder(for: variant).appendingPathComponent(".complete").path)
    }

    func refresh() {
        guard status != .downloading else { return }
        status = isDownloaded ? .downloaded : .notDownloaded
    }

    func start() {
        guard status != .downloading else { return }
        let variant = self.variant
        status = .downloading
        bytesDone = 0
        bytesTotal = 0
        task = Task { [weak self] in
            await self?.download(variant)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        fetcher.cancelCurrent()
        status = .notDownloaded
        bytesDone = 0
    }

    func delete() {
        cancel()
        try? FileManager.default.removeItem(at: modelFolder)
        status = .notDownloaded
    }

    /// Total size of the model's .safetensors weight files (used for the memory check).
    func weightsBytes() -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: modelFolder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.filter { $0.pathExtension == "safetensors" }.reduce(Int64(0)) { sum, url in
            sum + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    // MARK: Download

    private struct RemoteFile {
        let path: String
        let size: Int64
    }

    private func download(_ variant: GemmaVariant) async {
        do {
            let files = try await listFiles(variant)
            let total = files.reduce(Int64(0)) { $0 + $1.size }
            bytesTotal = total

            let folder = Self.folder(for: variant)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var root = Self.rootFolder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? root.setResourceValues(values)

            // Enough free space? (+300 MB margin)
            if let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage,
               free < total + 300_000_000 {
                let needGB = String(format: "%.1f", Double(total) / 1_000_000_000)
                throw AIError("Not enough free storage. The offline AI needs about \(needGB) GB.")
            }

            var finished: Int64 = 0
            for file in files {
                try Task.checkCancellation()
                let destination = folder.appendingPathComponent(file.path)
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                let existing = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) }
                if existing == file.size {
                    finished += file.size
                    bytesDone = finished
                    continue
                }
                let encodedPath = file.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file.path
                guard let url = URL(string: "https://huggingface.co/\(variant.id)/resolve/main/\(encodedPath)") else { continue }
                let base = finished
                try await fetcher.fetch(url, to: destination) { @Sendable (written: Int64) in
                    Task { @MainActor [weak self] in
                        self?.bytesDone = base + written
                    }
                }
                finished += file.size
                bytesDone = finished
            }

            try Data().write(to: folder.appendingPathComponent(".complete"))
            status = .downloaded
        } catch is CancellationError {
            status = .notDownloaded
        } catch let error as AIError {
            status = .failed(error.spoken)
        } catch let error as URLError where error.code == .cancelled {
            status = .notDownloaded
        } catch {
            status = .failed("Download failed: \(error.localizedDescription). Check your connection and try again.")
        }
        task = nil
    }

    private func listFiles(_ variant: GemmaVariant) async throws -> [RemoteFile] {
        guard let url = URL(string: "https://huggingface.co/api/models/\(variant.id)/tree/main") else { return [] }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let items = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw AIError("Couldn't get the model's file list from Hugging Face. Try again later.")
        }
        let skip: Set<String> = ["README.md", ".gitattributes"]
        return items.compactMap { item in
            guard (item["type"] as? String) == "file",
                  let path = item["path"] as? String,
                  !skip.contains(path), !path.hasSuffix(".png"), !path.hasSuffix(".jpg") else { return nil }
            let size = (item["size"] as? NSNumber)?.int64Value ?? 0
            return RemoteFile(path: path, size: size)
        }
    }
}

/// Downloads one file at a time with progress, using URLSessionDownloadDelegate.
final class FileFetcher: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var destination: URL?
    private var progress: (@Sendable (Int64) -> Void)?
    private var current: URLSessionDownloadTask?
    private var moveError: Error?
    private var lastReported: Int64 = 0

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 60 * 60 * 6
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    func fetch(_ url: URL, to destination: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                self.continuation = continuation
                self.destination = destination
                self.progress = progress
                self.moveError = nil
                self.lastReported = 0
                let task = session.downloadTask(with: url)
                self.current = task
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            self.cancelCurrent()
        }
    }

    func cancelCurrent() {
        lock.lock()
        let task = current
        lock.unlock()
        task?.cancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        lock.lock()
        let callback = progress
        let shouldReport = totalBytesWritten - lastReported >= 2_000_000 || totalBytesWritten < lastReported
        if shouldReport { lastReported = totalBytesWritten }
        lock.unlock()
        if shouldReport { callback?(totalBytesWritten) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        lock.lock()
        let dest = destination
        lock.unlock()
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        do {
            guard (200..<300).contains(status) else {
                throw AIError("The model server returned error \(status).")
            }
            guard let dest else { return }
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.moveItem(at: location, to: dest)
        } catch {
            lock.lock(); moveError = error; lock.unlock()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let cont = continuation
        continuation = nil
        current = nil
        let failure = error ?? moveError
        lock.unlock()
        if let failure {
            cont?.resume(throwing: failure)
        } else {
            cont?.resume()
        }
    }
}
