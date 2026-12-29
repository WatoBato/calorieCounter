import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sends one HTTP request. Tests swap in a fake.
public protocol HttpTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// The real network. Each request's `timeoutInterval` is the longest silence it allows, not its total time.
public struct URLSessionTransport: HttpTransport {
    /// One for the whole app: a session keeps its connections and is never freed.
    /// Ephemeral, so photos and answers never reach a disk cache.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 300
        configuration.timeoutIntervalForResource = 600
        return URLSession(configuration: configuration, delegate: KeyGuard(), delegateQueue: nil)
    }()

    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await Self.session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, httpResponse)
    }
}

/// Won't follow a redirect of a request that holds a key or a token: URLSession would send it to the new host.
/// The redirect itself then comes back as the reply.
private final class KeyGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        let hasSecret = ["x-api-key", "Authorization"].contains { task.originalRequest?.value(forHTTPHeaderField: $0) != nil }
        completionHandler(hasSecret ? nil : request)
    }
}
