import Foundation

/// Downloads one release asset. Every redirect and the final URL must pass `TrustPolicy`.
final class AssetDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let maxBytes: Int64
    private let configuration: URLSessionConfiguration
    private let onProgress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var failure: Error?
    private var saved = false

    init(destination: URL, maxBytes: Int64, configuration: URLSessionConfiguration = .ephemeral,
         onProgress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.maxBytes = maxBytes
        self.configuration = configuration
        self.onProgress = onProgress
    }

    func download(_ url: URL) async throws {
        guard TrustPolicy.isTrustedDownloadURL(url) else { throw UpdaterError.untrustedURL(url.absoluteString) }
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            lock.locked { continuation = c }
            session.downloadTask(with: request).resume()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, TrustPolicy.isTrustedDownloadURL(url) else {
            lock.locked { failure = UpdaterError.untrustedURL(request.url?.absoluteString ?? "(empty)") }
            completionHandler(nil)
            task.cancel()
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesWritten <= maxBytes, totalBytesExpectedToWrite <= maxBytes else {
            lock.locked { if failure == nil { failure = UpdaterError.downloadTooLarge(limit: maxBytes) } }
            downloadTask.cancel()
            return
        }
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(min(1, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard lock.locked({ failure == nil }) else { return }
        let result: Error? = {
            let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? -1
            guard status == 200 else {
                return UpdaterError.http(status: status, url: downloadTask.originalRequest?.url?.absoluteString ?? "")
            }
            guard let final = downloadTask.response?.url, TrustPolicy.isTrustedDownloadURL(final) else {
                return UpdaterError.untrustedURL(downloadTask.response?.url?.absoluteString ?? "(empty)")
            }
            do {
                try FileManager.default.moveItem(at: location, to: destination)
                return nil
            } catch {
                return error
            }
        }()
        lock.locked {
            guard failure == nil else { return }
            if let result { failure = result } else { saved = true }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (c, failure, saved) = lock.locked { () -> (CheckedContinuation<Void, Error>?, Error?, Bool) in
            defer { continuation = nil }
            return (continuation, self.failure, self.saved)
        }
        if let e = failure ?? error {
            c?.resume(throwing: e)
        } else if !saved {
            c?.resume(throwing: UpdaterError.downloadIncomplete)
        } else {
            c?.resume()
        }
    }
}

package enum ReleaseDownload {
    /// Downloads the release asset to `destination`, refusing any redirect away from GitHub.
    /// The sha256 is not checked here; `PackageVerifier.verify` does that.
    package static func download(_ update: AvailableUpdate, to destination: URL,
                                progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        try await AssetDownloader(destination: destination, maxBytes: Int64(update.size), onProgress: progress).download(update.downloadURL)
    }
}
