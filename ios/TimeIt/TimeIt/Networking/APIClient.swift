import Foundation

/// Seam for injecting a fake in tests and the UI-test mock.
protocol RatingFetching {
    func fetchRatings(lat: Double, lon: Double, activities: [ActivityInput]) async throws -> ForecastResponse
}

actor APIClient: RatingFetching {
    static let shared = APIClient()

    /// A stalled network gives up here instead of URLSession's 60 s default,
    /// so the first-load spinner never sits for a minute.
    static let requestTimeout: TimeInterval = 20

    /// Internal (not private) so the seam tests can pin the configuration.
    let session: URLSession

    init(session: URLSession? = nil) {
        self.session = session ?? Self.makeDefaultSession()
    }

    /// This client's own configured session — the timeout is not global to
    /// the other clients.
    private static func makeDefaultSession() -> URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = requestTimeout
        return URLSession(configuration: configuration)
    }

    func fetchRatings(lat: Double, lon: Double, activities: [ActivityInput]) async throws -> ForecastResponse {
        var request = URLRequest(url: APIConfig.baseURL.appendingPathComponent(APIConfig.ratingPath))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(RatingRequest(lat: lat, lon: lon, activities: activities))

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }

        switch http.statusCode {
        case 200...299:
            break
        case 502:
            throw APIError.providerUnavailable
        case 429:
            throw APIError.rateLimited(retryAfter: Self.retryAfterSeconds(http))
        case 400:
            throw APIError.validationRejection(body: data, activityLabels: activities.map(\.label))
                ?? APIError.serverError(statusCode: 400)
        default:
            throw APIError.serverError(statusCode: http.statusCode)
        }

        do {
            return try JSONDecoder().decode(ForecastResponse.self, from: data)
        } catch {
            throw APIError.invalidResponse
        }
    }

    /// `Retry-After` as whole seconds, the form the server sends. An
    /// HTTP-date or anything else reads as absent. Only the rating call
    /// reads it; the erase call treats a 429 like any other refusal.
    static func retryAfterSeconds(_ response: HTTPURLResponse) -> TimeInterval? {
        guard let value = response.value(forHTTPHeaderField: "Retry-After"),
              let seconds = Int(value.trimmingCharacters(in: .whitespaces)),
              seconds >= 0 else { return nil }
        return TimeInterval(seconds)
    }
}
