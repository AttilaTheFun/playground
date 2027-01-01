import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One short-lived, anonymous request. Reject redirects before the session can contact another host.
final class DependencyBrowserHTTP: NSObject, URLSessionDataDelegate {
    private let chunks: AsyncThrowingStream<Data, Error>.Continuation
    private let limit: Int

    private init(_ chunks: AsyncThrowingStream<Data, Error>.Continuation, limit: Int) {
        self.chunks = chunks
        self.limit = limit
    }

    static func read(_ url: URL, limit: Int) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 45
        let (stream, chunks) = AsyncThrowingStream<Data, Error>.makeStream()
        let delegate = DependencyBrowserHTTP(chunks, limit: limit)
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("Shaker", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        session.dataTask(with: request).resume()
        var data = Data()
        for try await chunk in stream {
            guard chunk.count <= limit - data.count else { throw DependencyBrowser.Failure.tooLarge }
            data.append(chunk)
        }
        try Task.checkCancellation()
        return data
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, response.expectedContentLength <= limit else {
            chunks.finish(throwing: status == 200 ? DependencyBrowser.Failure.tooLarge : .response(status))
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        chunks.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        chunks.finish(throwing: error)
    }
}
