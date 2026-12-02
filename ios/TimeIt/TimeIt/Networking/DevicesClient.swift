import Foundation

/// Why a "Delete my data" call failed, as far as the phone can know. The
/// two cases exist because they deserve different words on screen: only
/// the first may say "Nothing was deleted".
enum DataEraseError: Error, Equatable {
    /// The server's copy is certainly intact: the request never left the
    /// phone (no network, the host could not be found or reached), or the
    /// server answered with something other than its 204.
    case provenNotErased
    /// The request may have reached the server — and the server may have
    /// erased — before the failure (a timeout, a dropped connection, any
    /// other transport error). The phone cannot tell either way.
    case unconfirmed

    /// The URLSession failures that happen before a request can reach the
    /// server. Every other failure might have happened after it arrived.
    private static let neverSentCodes: Set<URLError.Code> = [
        .notConnectedToInternet,
        .cannotFindHost,
        .cannotConnectToHost,
    ]

    /// Classifies a failure from `URLSession` itself (no answer arrived).
    /// Anything not provably "never sent" is `unconfirmed` — the safe side.
    static func classifyingTransportFailure(_ error: Error) -> DataEraseError {
        if let urlError = error as? URLError, neverSentCodes.contains(urlError.code) {
            return .provenNotErased
        }
        return .unconfirmed
    }
}

/// The devices-route client (`PUT`/`DELETE /api/v1/devices/:deviceId`, and
/// the erase route `DELETE /api/v1/devices/:deviceId/data`).
/// Success is `204` (no body) — nothing to decode; for the PUT and DELETE,
/// non-OK statuses map like APIClient's (502 = provider failure, anything
/// else a server error). The erase call has its own rules (below).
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
    /// erased, so it throws and the phone deletes nothing. Every failure is
    /// a `DataEraseError`, saying whether the server's copy is known intact.
    func eraseDeviceData(deviceId: String) async throws {
        var request = URLRequest(url: Self.url(for: deviceId).appendingPathComponent("data"))
        request.httpMethod = "DELETE"
        request.timeoutInterval = APIClient.requestTimeout
        let response: URLResponse
        do {
            (_, response) = try await session.data(for: request)
        } catch {
            throw DataEraseError.classifyingTransportFailure(error)
        }
        guard let http = response as? HTTPURLResponse else {
            // Not an HTTP answer at all — nothing proves what the server did.
            throw DataEraseError.unconfirmed
        }
        guard http.statusCode == 204 else {
            // The server (or a captive portal) answered, and not with the
            // route's 204: nothing was erased.
            throw DataEraseError.provenNotErased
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
