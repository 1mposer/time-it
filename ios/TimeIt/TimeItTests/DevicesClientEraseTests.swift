import XCTest
@testable import TimeIt

/// The erase call (`DELETE /api/v1/devices/:deviceId/data`): the install's
/// id in the path, no body, the rating client's 20 s timeout, and success
/// on exactly a 204 — any other answer means nothing was erased.
final class DevicesClientEraseTests: XCTestCase {

    override func tearDown() {
        StubURLProtocol.statusCode = 200
        StubURLProtocol.headers = [:]
        StubURLProtocol.body = Data()
        StubURLProtocol.lastRequestBody = nil
        StubURLProtocol.lastRequest = nil
        super.tearDown()
    }

    private let installId = "9F3A0C1E-2B4D-4E6F-8A1B-3C5D7E9F0A2B"

    private func erase(status: Int, headers: [String: String] = [:]) async -> Error? {
        StubURLProtocol.statusCode = status
        StubURLProtocol.headers = headers
        let client = DevicesClient(session: StubURLProtocol.session())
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

    func testA200IsNotAnErase() async {
        let error = await erase(status: 200)

        XCTAssertEqual(error as? APIError, .invalidResponse, "only the route's 204 proves the erase")
    }

    func testA429IsRateLimited() async {
        let error = await erase(status: 429, headers: ["Retry-After": "60"])

        XCTAssertEqual(error as? APIError, .rateLimited(retryAfter: 60))
    }

    func testServerFailuresMapToServerErrors() async {
        let serverError = await erase(status: 500)
        let badRequest = await erase(status: 400)

        XCTAssertEqual(serverError as? APIError, .serverError(statusCode: 500))
        XCTAssertEqual(badRequest as? APIError, .serverError(statusCode: 400))
    }
}
