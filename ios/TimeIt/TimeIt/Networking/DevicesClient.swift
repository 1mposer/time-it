import Foundation

/// The devices-route client (`PUT`/`DELETE /api/v1/devices/:deviceId`, and
/// the erase route `DELETE /api/v1/devices/:deviceId/data`).
/// Success is `204` (no body) — nothing to decode; non-OK statuses map like
/// APIClient's (502 = provider failure, anything else a server error).
actor DevicesClient: DeviceSnapshotSending, DeviceDataErasing {
    static let shared = DevicesClient()

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func putSnapshot(deviceId: String, body: DeviceSnapshotBody) async throws {
        var request = URLRequest(url: Self.url(for: deviceId))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let (_, response) = try await session.data(for: request)
        try Self.check(response)
    }

    func deleteDevice(deviceId: String) async throws {
        var request = URLRequest(url: Self.url(for: deviceId))
        request.httpMethod = "DELETE"
        let (_, response) = try await session.data(for: request)
        try Self.check(response)
    }

    /// "Delete my data": `DELETE /api/v1/devices/:deviceId/data`, no body.
    /// It carries the rating client's 20 s timeout on the request itself, so
    /// the PUT/DELETE session is unchanged. Success is exactly the route's
    /// 204 — any other 2xx (a captive portal's 200, say) proves nothing was
    /// erased, so it throws and the phone deletes nothing.
    func eraseDeviceData(deviceId: String) async throws {
        var request = URLRequest(url: Self.url(for: deviceId).appendingPathComponent("data"))
        request.httpMethod = "DELETE"
        request.timeoutInterval = APIClient.requestTimeout
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        switch http.statusCode {
        case 204:
            return
        case 200...299:
            throw APIError.invalidResponse
        case 429:
            throw APIError.rateLimited(retryAfter: APIClient.retryAfterSeconds(http))
        case 502:
            throw APIError.providerUnavailable
        default:
            throw APIError.serverError(statusCode: http.statusCode)
        }
    }

    private static func url(for deviceId: String) -> URL {
        APIConfig.baseURL.appendingPathComponent("\(APIConfig.devicesPath)/\(deviceId)")
    }

    private static func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        switch http.statusCode {
        case 200...299:
            return
        case 502:
            throw APIError.providerUnavailable
        default:
            throw APIError.serverError(statusCode: http.statusCode)
        }
    }
}
