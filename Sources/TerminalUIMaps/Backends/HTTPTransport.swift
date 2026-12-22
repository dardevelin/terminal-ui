import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Synchronization

/// An HTTP GET a backend makes.
public struct HTTPRequest: Sendable, Hashable {
    /// The address to fetch.
    public var url: URL
    /// Header fields to send, keyed by field name.
    public var headers: [String: String]

    /// A GET of `url` with the given header fields.
    public init(url: URL, headers: [String: String] = [:]) {
        self.url = url
        self.headers = headers
    }
}

/// What came back.
public struct HTTPResponse: Sendable, Hashable {
    /// The HTTP status code the server answered with.
    public var statusCode: Int
    /// The response body's bytes, empty when there was none.
    public var body: [UInt8]

    /// A response with the given status and body.
    public init(statusCode: Int, body: [UInt8]) {
        self.statusCode = statusCode
        self.body = body
    }
}

/// How backends reach the network: injected, so tests answer from a stub
/// and make no network calls.
public protocol HTTPTransport: Sendable {
    /// Performs the request and returns what the server answered, whatever
    /// its status; throws only when no answer came.
    func get(_ request: HTTPRequest) async throws -> HTTPResponse
}

/// HTTP status codes a backend tells apart (RFC 9110 §15).
enum HTTPStatus {
    static let ok = 200
    static let noContent = 204
    static let notFound = 404
    static let successful = 200..<300
}

/// The transport over `URLSession`. The session's own handling applies:
/// it follows redirects, and inflates a `Content-Encoding: gzip` body before
/// handing it over (on Linux, as libcurl is asked to) — the vector tile
/// decoder takes the bytes either way.
public struct URLSessionTransport: HTTPTransport {
    #if canImport(FoundationNetworking)
    private let session: RoutedSession
    #else
    private let session: URLSession
    #endif
    private let maximumResponseSize: Int

    /// How long a request may wait for its server, the way a map wants it:
    /// short enough that a tile which will not come is given up on.
    public static let defaultTimeout: TimeInterval = 30

    /// The most bytes a response's body may have unless told otherwise, 64
    /// MiB: a tile is under a megabyte, a street photo a few, and a route
    /// across a continent with every step some tens.
    public static let defaultMaximumResponseSize = 64 << 20

    /// A transport over `session`, the shared one unless another is given,
    /// that refuses a body of more than ``defaultMaximumResponseSize``.
    public init(session: URLSession = .shared) {
        self.init(session: session, maximumResponseSize: URLSessionTransport.defaultMaximumResponseSize)
    }

    /// A transport over `session`, the shared one unless another is given,
    /// that refuses a body of more than `maximumResponseSize` bytes, counted
    /// once the session has inflated it. On Linux the requests go through a
    /// session of the transport's own, of `session`'s configuration, and a
    /// delegate `session` has is not asked.
    public init(session: URLSession = .shared, maximumResponseSize: Int) {
        #if canImport(FoundationNetworking)
        self.session = session === URLSession.shared ? .shared : RoutedSession(session.configuration)
        #else
        self.session = session
        #endif
        self.maximumResponseSize = maximumResponseSize
    }

    /// Fetches the request through the session, waiting at most
    /// ``defaultTimeout`` for the server; any status is returned, not
    /// thrown. A body past the transport's limit throws
    /// ``MapServiceError/invalidResponse(_:)`` as soon as it is, the rest
    /// not fetched.
    public func get(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url, timeoutInterval: URLSessionTransport.defaultTimeout)
        for (field, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: field)
        }
        let (body, response) = try await BoundedFetch(limit: maximumResponseSize).run { fetch in
            session.dataTask(with: urlRequest, reportingTo: fetch)
        }
        guard let http = response as? HTTPURLResponse else {
            throw MapServiceError.invalidResponse("not an HTTP response")
        }
        return HTTPResponse(statusCode: http.statusCode, body: body)
    }
}

/// One data task whose body is counted as it arrives, and which is
/// cancelled once it is past a limit. `URLSession.data(for:)` hands over a
/// body whole, and its `bytes(for:)` a byte at a time, and not on Linux.
private final class BoundedFetch: NSObject, URLSessionDataDelegate {
    private struct State {
        var body: [UInt8] = []
        var isTooLarge = false
        var outcome: Result<Void, any Error>?
        var waiter: CheckedContinuation<Void, any Error>?
    }

    private let limit: Int
    private let state = Mutex(State())

    init(limit: Int) {
        self.limit = limit
    }

    /// The body and response of the task `makeTask` makes, which reports
    /// to the fetch it is given.
    func run(_ makeTask: (BoundedFetch) -> URLSessionDataTask) async throws -> ([UInt8], URLResponse?) {
        let task = makeTask(self)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // A task cancelled before it began may have ended already.
                let outcome = state.withLock { state in
                    if state.outcome == nil { state.waiter = continuation }
                    return state.outcome
                }
                if let outcome { continuation.resume(with: outcome) } else { task.resume() }
            }
        } onCancel: {
            task.cancel()
        }
        return (state.withLock { $0.body }, task.response)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        // The length the server states, when it does, saves reading up to
        // the limit; it is not trusted to be under it.
        let stated = dataTask.response?.expectedContentLength ?? 0
        let isTooLarge = state.withLock { state in
            state.isTooLarge = state.isTooLarge || stated > Int64(limit) || data.count > limit - state.body.count
            if !state.isTooLarge { state.body += data }
            return state.isTooLarge
        }
        if isTooLarge { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let host = task.originalRequest?.url?.host() ?? "server"
        let (waiter, outcome) = state.withLock { state in
            let outcome: Result<Void, any Error> = if state.isTooLarge {
                .failure(MapServiceError.invalidResponse("\(host): a response of more than \(limit) bytes"))
            } else if let error {
                .failure(error)
            } else {
                .success(())
            }
            state.outcome = outcome
            defer { state.waiter = nil }
            return (state.waiter, outcome)
        }
        waiter?.resume(with: outcome)
    }
}

#if canImport(FoundationNetworking)
/// A session that reports each task's events to a fetch of its own.
/// swift-corelibs-foundation reports them to the session's delegate or to no
/// one: a task's `delegate` is not asked, and a session cannot be given a
/// delegate once made, so this one is made from another's configuration.
private final class RoutedSession: Sendable {
    /// What stands in for `URLSession.shared`, so the backends share its
    /// connections.
    static let shared = RoutedSession(.default)

    private let session: URLSession
    private let router = Router()

    init(_ configuration: URLSessionConfiguration) {
        session = URLSession(configuration: configuration, delegate: router, delegateQueue: nil)
    }

    deinit {
        // A session holds its delegate until it is told it is done with.
        session.finishTasksAndInvalidate()
    }

    func dataTask(with request: URLRequest, reportingTo fetch: BoundedFetch) -> URLSessionDataTask {
        let task = session.dataTask(with: request)
        router.fetches.withLock { $0[task.taskIdentifier] = fetch }
        return task
    }

    private final class Router: NSObject, URLSessionDataDelegate {
        /// The fetches under way, by their tasks' identifiers.
        let fetches = Mutex<[Int: BoundedFetch]>([:])

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            fetches.withLock { $0[dataTask.taskIdentifier] }?.urlSession(session, dataTask: dataTask, didReceive: data)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            fetches.withLock { $0.removeValue(forKey: task.taskIdentifier) }?
                .urlSession(session, task: task, didCompleteWithError: error)
        }
    }
}
#else
extension URLSession {
    fileprivate func dataTask(with request: URLRequest, reportingTo fetch: BoundedFetch) -> URLSessionDataTask {
        let task = dataTask(with: request)
        task.delegate = fetch
        return task
    }
}
#endif

/// Why a backend request failed.
public enum MapServiceError: Error, Sendable, Equatable {
    /// The server answered with a status that is not success.
    case httpStatus(Int, url: URL)
    /// The response could not be read as the service documents it.
    case invalidResponse(String)
    /// The router found no route between the places.
    case noRoute(String)
    /// The backend does not offer what was asked, such as a travel mode.
    case unsupported(String)
}

/// The header every request names its application in, as OpenStreetMap's
/// tile and Nominatim usage policies require an application to identify
/// itself (RFC 9110 §10.1.5).
enum MapUserAgent {
    static let headerField = "User-Agent"
}

extension HTTPTransport {
    /// A GET that succeeds with a 2xx body, or throws.
    func body(of request: HTTPRequest) async throws -> [UInt8] {
        let response = try await get(request)
        guard HTTPStatus.successful.contains(response.statusCode) else {
            throw MapServiceError.httpStatus(response.statusCode, url: request.url)
        }
        return response.body
    }

    /// A GET whose JSON body decodes as `type`.
    func json<Value: Decodable>(_ type: Value.Type, from request: HTTPRequest) async throws -> Value {
        let body = try await body(of: request)
        do {
            return try JSONDecoder().decode(type, from: Data(body))
        } catch {
            throw MapServiceError.invalidResponse("\(request.url.host() ?? "server"): \(error)")
        }
    }
}
