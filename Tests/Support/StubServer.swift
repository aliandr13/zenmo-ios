import Foundation
@testable import ZenmoApp

/// A fake back end: every request of a session made by `makeSession()` goes to `handler` instead of the network.
/// The handler runs on a URL-loading thread, and the requests it saw are recorded in order.
///
/// `URLProtocol` is registered by class, so the stub is global: suites that use it must be `.serialized`.
final class StubServer: @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, Data?) throws -> (status: Int, body: Data)

    nonisolated(unsafe) private static var current: StubServer?
    private static let currentLock = NSLock()

    private let lock = NSLock()
    private let handler: Handler
    private var recorded: [RecordedRequest] = []

    init(handler: @escaping Handler) {
        self.handler = handler
        Self.currentLock.withLock { Self.current = self }
    }

    /// A session whose requests are answered by this stub.
    func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    var requests: [RecordedRequest] {
        lock.withLock { recorded }
    }

    func requests(to path: String) -> [RecordedRequest] {
        requests.filter { $0.path == path }
    }

    fileprivate static func respond(to request: URLRequest) throws -> (HTTPURLResponse, Data) {
        guard let server = currentLock.withLock({ current }) else {
            throw URLError(.cannotConnectToHost)
        }
        let body = request.bodyData
        server.lock.withLock {
            server.recorded.append(RecordedRequest(request: request, body: body))
        }
        let (status, data) = try server.handler(request, body)
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": "application/json"]) else {
            throw URLError(.badServerResponse)
        }
        return (response, data)
    }
}

struct RecordedRequest: Sendable {
    let method: String
    let path: String
    let authorization: String?
    let body: Data?

    init(request: URLRequest, body: Data?) {
        method = request.httpMethod ?? "GET"
        path = request.url?.path ?? ""
        authorization = request.value(forHTTPHeaderField: "Authorization")
        self.body = body
    }

    func decodedBody<T: Decodable>(as type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: body ?? Data())
    }
}

final class StubURLProtocol: URLProtocol {
    override static func canInit(with request: URLRequest) -> Bool { true }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let (response, data) = try StubServer.respond(to: request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private extension URLRequest {
    /// `URLSession` hands a `URLProtocol` the body as a stream, not as `httpBody`.
    var bodyData: Data? {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

/// Holds a stub response until the test opens it, so the test can act while a request is in flight.
///
/// Warning: `pass()` blocks a URL-loading thread, and the system may run every `URLProtocol` on that one thread. Send
/// no other stubbed request between `waitUntilReached()` and `open()`: it could hang until the CI job times out.
final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private let opened = DispatchSemaphore(value: 0)
    private var reached = false
    private var waiter: CheckedContinuation<Void, Never>?

    /// Called by the stub handler (a URL-loading thread, never async code): blocks until `open()`.
    func pass() {
        let waiting = lock.withLock {
            reached = true
            defer { waiter = nil }
            return waiter
        }
        waiting?.resume()
        opened.wait()
    }

    /// Returns once the handler has reached `pass()`.
    func waitUntilReached() async {
        await withCheckedContinuation { continuation in
            let alreadyReached = lock.withLock {
                if !reached { waiter = continuation }
                return reached
            }
            if alreadyReached { continuation.resume() }
        }
    }

    func open() {
        opened.signal()
    }
}

/// JSON body for a stub response.
func json(_ string: String) -> Data {
    Data(string.utf8)
}

/// Collects values from `@Sendable` callbacks (e.g. the auth-failure handler) for later checks.
final class Recorder<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Value] = []

    func append(_ value: Value) {
        lock.withLock { stored.append(value) }
    }

    var values: [Value] {
        lock.withLock { stored }
    }
}
