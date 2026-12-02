import XCTest
@testable import TimeIt

/// A URLProtocol that never answers: every request fails with
/// `failureCode`, the way URLSession reports a dead network, a host it
/// cannot find, or a timeout. (`StubURLProtocol` always answers.)
final class FailingURLProtocol: URLProtocol {
    static var failureCode: URLError.Code = .notConnectedToInternet

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(Self.failureCode))
    }

    override func stopLoading() {}

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FailingURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

/// The erase call (`DELETE /api/v1/devices/:deviceId/data`): the install's
/// id in the path, no body, the rating client's 20 s timeout, and success
/// on exactly a 204. A failure says whether the phone KNOWS nothing was
/// erased (the request never left, or the server refused it) or cannot
/// tell (the request may have reached the server before it failed).
final class DevicesClientEraseTests: XCTestCase {

    override func tearDown() {
        StubURLProtocol.statusCode = 200
        StubURLProtocol.headers = [:]
        StubURLProtocol.body = Data()
        StubURLProtocol.lastRequestBody = nil
        StubURLProtocol.lastRequest = nil
        FailingURLProtocol.failureCode = .notConnectedToInternet
        super.tearDown()
    }

    private let installId = "9F3A0C1E-2B4D-4E6F-8A1B-3C5D7E9F0A2B"

    /// The server's real error envelope, as the erase route sends it.
    private static func serverErrorBody(_ message: String) -> String {
        #"{"errors":[{"message":"\#(message)"}]}"#
    }

    /// The erase call against a server that answers `status` with `body`.
    private func erase(status: Int, headers: [String: String] = [:], body: String = "") async -> Error? {
        StubURLProtocol.statusCode = status
        StubURLProtocol.headers = headers
        StubURLProtocol.body = Data(body.utf8)
        return await runErase(with: DevicesClient(session: StubURLProtocol.session()))
    }

    /// The erase call when no answer ever arrives.
    private func erase(failingWith failureCode: URLError.Code) async -> Error? {
        FailingURLProtocol.failureCode = failureCode
        return await runErase(with: DevicesClient(session: FailingURLProtocol.session()))
    }

    private func runErase(with client: DevicesClient) async -> Error? {
        do {
            try await client.eraseDeviceData(deviceId: installId)
            return nil
        } catch {
            return error
        }
    }

    func testTheRequestIsADeleteOfTheInstallsDataPathWithNoBody() async throws {
        let error = await erase(status: 204)

        XCTAssertNil(error, "a 204 is success")
        let request = try XCTUnwrap(StubURLProtocol.lastRequest)
        XCTAssertEqual(request.httpMethod, "DELETE")
        XCTAssertEqual(request.url?.path, "/api/v1/devices/\(installId)/data")
        XCTAssertTrue(StubURLProtocol.lastRequestBody?.isEmpty ?? true, "no body")
        XCTAssertNil(request.value(forHTTPHeaderField: "Content-Type"))
    }

    func testTheRequestGivesUpAfterTwentySeconds() async throws {
        _ = await erase(status: 204)

        XCTAssertEqual(StubURLProtocol.lastRequest?.timeoutInterval, APIClient.requestTimeout)
        XCTAssertEqual(APIClient.requestTimeout, 20)
    }

    /// Any answer but the route's 204 proves nothing was erased — a captive
    /// portal's 200 included.
    func testEveryAnswerButA204IsProvenNotErased() async {
        let answers: [(status: Int, headers: [String: String], body: String)] = [
            (200, [:], "<html>Sign in to the Wi-Fi</html>"),
            // The route's validation 400 names the field, like every `400`.
            (400, [:], #"{"errors":[{"path":"deviceId","message":"deviceId must be a UUID"}]}"#),
            (429, ["Retry-After": "60"], Self.serverErrorBody("Too many requests — try again shortly")),
            (500, [:], Self.serverErrorBody("Internal server error")),
            (502, [:], Self.serverErrorBody("Weather data unavailable")),
        ]
        for answer in answers {
            let error = await erase(status: answer.status, headers: answer.headers, body: answer.body)

            XCTAssertEqual(error as? DataEraseError, .provenNotErased, "HTTP \(answer.status)")
        }
    }

    /// The request never left the phone: no network, or no server to reach.
    func testFailuresBeforeTheRequestLeftAreProvenNotErased() async {
        let neverSentCodes: [URLError.Code] = [.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost]
        for failureCode in neverSentCodes {
            let error = await erase(failingWith: failureCode)

            XCTAssertEqual(error as? DataEraseError, .provenNotErased, "URLError \(failureCode.rawValue)")
        }
    }

    /// The request may have reached the server, and the server may have
    /// erased, before the answer was lost — the phone cannot know.
    func testEveryOtherTransportFailureIsUnconfirmed() async {
        let maybeArrivedCodes: [URLError.Code] = [.timedOut, .networkConnectionLost, .secureConnectionFailed, .cancelled]
        for failureCode in maybeArrivedCodes {
            let error = await erase(failingWith: failureCode)

            XCTAssertEqual(error as? DataEraseError, .unconfirmed, "URLError \(failureCode.rawValue)")
        }
    }
}
