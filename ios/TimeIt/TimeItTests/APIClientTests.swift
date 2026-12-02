import XCTest
@testable import TimeIt

/// Answers every request with one canned status, headers and body, and
/// records the request it saw — no network.
final class StubURLProtocol: URLProtocol {
    static var statusCode = 200
    static var headers: [String: String] = [:]
    static var body = Data()
    static var lastRequestBody: Data?
    /// The last request as the stub saw it — URL, method, timeout.
    static var lastRequest: URLRequest?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = request
        Self.lastRequestBody = request.httpBody ?? request.httpBodyStream.map(Self.read)
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.statusCode,
                                       httpVersion: "HTTP/1.1", headerFields: Self.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func read(_ stream: InputStream) -> Data {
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

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

/// The rating client: its own session's timeout, and how each status the
/// server can answer maps onto the dashboard's error rules.
final class APIClientTests: XCTestCase {

    override func tearDown() {
        StubURLProtocol.statusCode = 200
        StubURLProtocol.headers = [:]
        StubURLProtocol.body = Data()
        StubURLProtocol.lastRequestBody = nil
        super.tearDown()
    }

    private func fetch(status: Int, headers: [String: String] = [:], body: String = "{}") async -> Error? {
        StubURLProtocol.statusCode = status
        StubURLProtocol.headers = headers
        StubURLProtocol.body = Data(body.utf8)
        let client = APIClient(session: StubURLProtocol.session())
        do {
            _ = try await client.fetchRatings(lat: 25.2048, lon: 55.2708, activities: [])
            return nil
        } catch {
            return error
        }
    }

    // MARK: timeout

    func testTheDefaultSessionTimesOutAfterTwentySeconds() async {
        let timeout = await APIClient().session.configuration.timeoutIntervalForRequest

        XCTAssertEqual(timeout, 20, "a stalled network must not hold the spinner for the 60 s default")
    }

    func testAnInjectedSessionStillWins() async {
        let custom = StubURLProtocol.session()
        let session = await APIClient(session: custom).session

        XCTAssertTrue(session === custom)
    }

    // MARK: status mapping

    func testA429CarriesItsRetryAfterSeconds() async {
        let error = await fetch(status: 429, headers: ["Retry-After": "30"],
                                body: #"{"errors":[{"message":"Too many requests — try again shortly"}]}"#)

        XCTAssertEqual(error as? APIError, .rateLimited(retryAfter: 30))
        XCTAssertEqual((error as? APIError)?.isTransient, true)
    }

    func testA429WithoutRetryAfterIsStillRateLimited() async {
        let error = await fetch(status: 429)

        XCTAssertEqual(error as? APIError, .rateLimited(retryAfter: nil))
    }

    func testServerFailuresAreTransient() async {
        for status in [500, 503] {
            let error = await fetch(status: status) as? APIError
            XCTAssertEqual(error, .serverError(statusCode: status))
            XCTAssertEqual(error?.isTransient, true, "\(status) is worth a retry")
        }
    }

    func testA400IsNotTransient() async {
        let error = await fetch(status: 400) as? APIError

        XCTAssertEqual(error, .serverError(statusCode: 400))
        XCTAssertEqual(error?.isTransient, false)
    }

    // MARK: coordinates on the wire

    func testTheRatingBodySendsCoordinatesToTwoDecimals() async throws {
        _ = await fetch(status: 200)
        let body = try XCTUnwrap(StubURLProtocol.lastRequestBody)

        XCTAssertEqual(try Self.coordinateTexts(in: body, keys: ["lat", "lon"]), ["25.2", "55.27"])
    }

    func testTheRatingRequestEncodesCoordinatesToTwoDecimals() throws {
        let data = try JSONEncoder().encode(RatingRequest(lat: 25.162749, lon: -55.207712, activities: []))

        XCTAssertEqual(try Self.coordinateTexts(in: data, keys: ["lat", "lon"]), ["25.16", "-55.21"])
    }

    func testTheDeviceSnapshotEncodesItsHomeToTwoDecimals() throws {
        let body = DeviceSnapshotBody(apnsToken: "aa",
                                      home: DeviceSnapshotBody.Home(lat: -33.868819, lon: 151.209295),
                                      activities: [])
        let data = try JSONEncoder().encode(body)

        XCTAssertEqual(try Self.coordinateTexts(in: data, keys: ["lat", "lon"]), ["-33.87", "151.21"])
    }

    /// The literal number text after each `"key":` — a decoded Double can't
    /// show how many decimals went over the wire.
    static func coordinateTexts(in data: Data, keys: [String]) throws -> [String] {
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        return try keys.map { key in
            let regex = try NSRegularExpression(pattern: "\"\(key)\":(-?[0-9.eE+-]+)")
            let match = try XCTUnwrap(regex.firstMatch(in: json, range: NSRange(json.startIndex..., in: json)),
                                      "\(key) in \(json)")
            return String(json[Range(match.range(at: 1), in: json)!])
        }
    }
}
