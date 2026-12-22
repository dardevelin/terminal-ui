import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Synchronization
import Testing
@testable import TerminalUIMaps

/// A server inside the process: it answers a URL whose path is a number
/// with that many bytes, a chunk at a time, and `/hang` never.
private final class ByteServer: URLProtocol {
    static let chunk = 1_000

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ByteServer.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let count = Int(url.lastPathComponent) else { return }
        let headers = url.query == "length" ? ["Content-Length": String(count)] : [:]
        guard let response = HTTPURLResponse(url: url, statusCode: count == 0 ? 404 : 200, httpVersion: "HTTP/1.1",
                                             headerFields: headers) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for start in stride(from: 0, to: count, by: Self.chunk) {
            client?.urlProtocol(self, didLoad: Data(repeating: 7, count: min(Self.chunk, count - start)))
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite("The URLSession transport")
struct URLSessionTransportTests {
    private func request(_ path: String) throws -> HTTPRequest {
        HTTPRequest(url: try #require(URL(string: "https://bytes.test/\(path)")))
    }

    @Test func aBodyUpToTheLimitArrivesWhole() async throws {
        let transport = URLSessionTransport(session: ByteServer.session, maximumResponseSize: 4_500)
        let response = try await transport.get(request("4500"))
        #expect(response.statusCode == 200)
        #expect(response.body == [UInt8](repeating: 7, count: 4_500))
    }

    @Test func anEmptyAnswerOfAnyStatusIsReturned() async throws {
        let response = try await URLSessionTransport(session: ByteServer.session).get(request("0"))
        #expect(response == HTTPResponse(statusCode: 404, body: []))
    }

    @Test(arguments: ["4501", "4501?length", "900000"])
    func aBodyPastTheLimitIsRefused(path: String) async throws {
        let transport = URLSessionTransport(session: ByteServer.session, maximumResponseSize: 4_500)
        let request = try request(path)
        await #expect(throws: MapServiceError.invalidResponse("bytes.test: a response of more than 4500 bytes")) {
            try await transport.get(request)
        }
    }

    @Test func aRequestIsCancelledWithItsTask() async throws {
        let transport = URLSessionTransport(session: ByteServer.session)
        let request = try request("hang")
        let task = Task { try await transport.get(request) }
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
    }
}
