import XCTest
@testable import TimeIt

/// The client half of the wire contract, through each real client over a
/// stubbed network: the method, the path, the body's shape against the
/// shared build-11 fixtures, and what each answer the server can give
/// becomes. (The erase call has its own file, DevicesClientEraseTests.)
///
/// The error envelopes are the server's real `{ "errors": [...] }` bodies.
/// Each mapping pinned here is what the client does today.
final class ClientWireContractTests: XCTestCase {

    override func tearDown() {
        StubURLProtocol.statusCode = 200
        StubURLProtocol.headers = [:]
        StubURLProtocol.body = Data()
        StubURLProtocol.lastRequestBody = nil
        StubURLProtocol.lastRequest = nil
        super.tearDown()
    }

    private static let tooManyRequestsBody = #"{"errors":[{"message":"Too many requests — try again shortly"}]}"#
    private static let internalErrorBody = #"{"errors":[{"message":"Internal server error"}]}"#
    private static let weatherUnavailableBody = #"{"errors":[{"message":"Weather data unavailable"}]}"#

    private func answer(_ status: Int, headers: [String: String] = [:], body: String = "") {
        StubURLProtocol.statusCode = status
        StubURLProtocol.headers = headers
        StubURLProtocol.body = Data(body.utf8)
    }

    private func sentBodyKeyPaths(file: StaticString = #filePath, line: UInt = #line) throws -> Set<String> {
        let body = try XCTUnwrap(StubURLProtocol.lastRequestBody, "a body was sent", file: file, line: line)
        return SharedWireFixtures.keyPaths(of: try JSONSerialization.jsonObject(with: body))
    }

    /// Runs `call`, returning what it threw (nil on success).
    private func errorThrown(by call: () async throws -> Void) async -> Error? {
        do {
            try await call()
            return nil
        } catch {
            return error
        }
    }

    // MARK: POST /api/v1/rating

    private let build11Inputs = [Build11Activities.morningRun.activityInput,
                                 Build11Activities.stargazing.activityInput]

    private func fetchRatings() async -> Error? {
        let client = APIClient(session: StubURLProtocol.session())
        return await errorThrown {
            _ = try await client.fetchRatings(lat: Build11Activities.homeLatitude,
                                              lon: Build11Activities.homeLongitude,
                                              activities: self.build11Inputs)
        }
    }

    func testTheRatingCallIsAJSONPostWithTheBuild11BodyShape() async throws {
        answer(200, body: Fixtures.forecastResponseJSON(hourCount: 3))

        let error = await fetchRatings()

        XCTAssertNil(error, "a 200 with a forecast decodes")
        let request = try XCTUnwrap(StubURLProtocol.lastRequest)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/api/v1/rating")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(try sentBodyKeyPaths(),
                       SharedWireFixtures.keyPaths(of: try SharedWireFixtures.jsonObject("rating.json")))
    }

    func testARatingValidation400NamesTheActivityFromItsPath() async {
        answer(400, body: #"{"errors":[{"path":"activities[1].thresholds.cloudCover","message":"min greater than max"}]}"#)

        let error = await fetchRatings()

        XCTAssertEqual(error as? APIError,
                       .validationRejected(message: "\"Stargazing\" was rejected by the server: min greater than max"))
    }

    func testEveryOtherRatingAnswerMapsToItsError() async {
        let answers: [(status: Int, headers: [String: String], body: String, expected: APIError)] = [
            (429, ["Retry-After": "30"], Self.tooManyRequestsBody, .rateLimited(retryAfter: 30)),
            (500, [:], Self.internalErrorBody, .serverError(statusCode: 500)),
            (502, [:], Self.weatherUnavailableBody, .providerUnavailable),
        ]
        for answerCase in answers {
            answer(answerCase.status, headers: answerCase.headers, body: answerCase.body)

            let error = await fetchRatings()

            XCTAssertEqual(error as? APIError, answerCase.expected, "HTTP \(answerCase.status)")
        }
    }

    // MARK: PUT /api/v1/devices/:deviceId

    private func build11SnapshotBody() -> DeviceSnapshotBody {
        DeviceSnapshotBody(apnsToken: Build11Activities.apnsToken,
                           home: DeviceSnapshotBody.Home(lat: Build11Activities.homeLatitude,
                                                         lon: Build11Activities.homeLongitude),
                           activities: build11Inputs)
    }

    private func putSnapshot() async -> Error? {
        let client = DevicesClient(session: StubURLProtocol.session())
        let body = build11SnapshotBody()
        return await errorThrown {
            try await client.putSnapshot(deviceId: Build11Activities.deviceId, body: body)
        }
    }

    func testTheSnapshotIsAJSONPutToTheInstallsPathWithTheBuild11BodyShape() async throws {
        answer(204)

        let error = await putSnapshot()

        XCTAssertNil(error, "a 204 is success")
        let request = try XCTUnwrap(StubURLProtocol.lastRequest)
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.path, "/api/v1/devices/\(Build11Activities.deviceId)")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let fixture = try XCTUnwrap(SharedWireFixtures.jsonObject("device-snapshot.json") as? [String: Any])
        XCTAssertEqual(try sentBodyKeyPaths(), SharedWireFixtures.keyPaths(of: try XCTUnwrap(fixture["body"])))
    }

    /// A 429 is not read for `Retry-After` here: the snapshot is re-sent on
    /// the next trigger anyway, so it is one more server error.
    func testEverySnapshotFailureMapsToItsError() async {
        let answers: [(status: Int, headers: [String: String], body: String, expected: APIError)] = [
            (400, [:], #"{"errors":[{"path":"activities[0].label","message":"label must be a non-empty string"}]}"#,
             .serverError(statusCode: 400)),
            (429, ["Retry-After": "60"], Self.tooManyRequestsBody, .serverError(statusCode: 429)),
            (500, [:], Self.internalErrorBody, .serverError(statusCode: 500)),
            (502, [:], Self.weatherUnavailableBody, .providerUnavailable),
        ]
        for answerCase in answers {
            answer(answerCase.status, headers: answerCase.headers, body: answerCase.body)

            let error = await putSnapshot()

            XCTAssertEqual(error as? APIError, answerCase.expected, "HTTP \(answerCase.status)")
        }
    }

    // MARK: DELETE /api/v1/devices/:deviceId (opt-out)

    private func deleteDevice() async -> Error? {
        let client = DevicesClient(session: StubURLProtocol.session())
        return await errorThrown {
            try await client.deleteDevice(deviceId: Build11Activities.deviceId)
        }
    }

    func testTheOptOutIsADeleteOfTheInstallsPathWithNoBody() async throws {
        answer(204)

        let error = await deleteDevice()

        XCTAssertNil(error, "a 204 is success")
        let request = try XCTUnwrap(StubURLProtocol.lastRequest)
        XCTAssertEqual(request.httpMethod, "DELETE")
        XCTAssertEqual(request.url?.path, "/api/v1/devices/\(Build11Activities.deviceId)")
        XCTAssertTrue(StubURLProtocol.lastRequestBody?.isEmpty ?? true, "no body")
    }

    func testEveryOptOutFailureMapsToItsError() async {
        let answers: [(status: Int, headers: [String: String], body: String, expected: APIError)] = [
            (429, ["Retry-After": "60"], Self.tooManyRequestsBody, .serverError(statusCode: 429)),
            (500, [:], Self.internalErrorBody, .serverError(statusCode: 500)),
            (502, [:], Self.weatherUnavailableBody, .providerUnavailable),
        ]
        for answerCase in answers {
            answer(answerCase.status, headers: answerCase.headers, body: answerCase.body)

            let error = await deleteDevice()

            XCTAssertEqual(error as? APIError, answerCase.expected, "HTTP \(answerCase.status)")
        }
    }

    // MARK: POST /api/v1/feedback

    private func sendFeedback() async -> Error? {
        let client = FeedbackClient(session: StubURLProtocol.session())
        let body = FeedbackBody(deviceId: Build11Activities.deviceId,
                                message: "Love the night window for stargazing.\nCould the card show wind direction too?",
                                appVersion: "1.0", build: "11", iosVersion: "18.1", kind: .liked)
        return await errorThrown {
            try await client.send(body)
        }
    }

    func testFeedbackIsAJSONPostWithTheBuild11BodyShape() async throws {
        answer(204)

        let error = await sendFeedback()

        XCTAssertNil(error, "a 204 is success")
        let request = try XCTUnwrap(StubURLProtocol.lastRequest)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/api/v1/feedback")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(try sentBodyKeyPaths(),
                       SharedWireFixtures.keyPaths(of: try SharedWireFixtures.jsonObject("feedback-with-kind.json")))
    }

    /// The sheet shows its own throttle copy for exactly
    /// `.serverError(statusCode: 429)` (FeedbackViewModel), so the 429 must
    /// arrive as that, not as the rating client's `.rateLimited`.
    func testEveryFeedbackFailureMapsToItsError() async {
        let answers: [(status: Int, headers: [String: String], body: String, expected: APIError)] = [
            (400, [:], #"{"errors":[{"path":"message","message":"message must be a non-empty string"}]}"#,
             .serverError(statusCode: 400)),
            (429, [:], #"{"errors":[{"message":"Too many suggestions today — try again tomorrow"}]}"#,
             .serverError(statusCode: 429)),
            (429, ["Retry-After": "60"], Self.tooManyRequestsBody, .serverError(statusCode: 429)),
            (500, [:], Self.internalErrorBody, .serverError(statusCode: 500)),
            (502, [:], Self.weatherUnavailableBody, .serverError(statusCode: 502)),
        ]
        for answerCase in answers {
            answer(answerCase.status, headers: answerCase.headers, body: answerCase.body)

            let error = await sendFeedback()

            XCTAssertEqual(error as? APIError, answerCase.expected, "HTTP \(answerCase.status)")
        }
    }
}
