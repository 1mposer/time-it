import Foundation

/// Maps the backend's status codes to client errors. 502, 429 and any 5xx
/// are transient (retry framing; a cached forecast stays up); a 500 keeps
/// its own message, so it still reads differently from a 502; 400 is a
/// validation rejection — should be unreachable since the editor mirrors
/// the server's rules, but surfaced non-crashingly as a backstop.
enum APIError: Error, Equatable {
    /// 502 — upstream weather provider failed. Transient.
    case providerUnavailable
    /// 400 — the server rejected the request body (atomic validation).
    case validationRejected(message: String)
    /// 429 — the server's request limit. `retryAfter` is the response's
    /// `Retry-After` in seconds, when it sent one.
    case rateLimited(retryAfter: TimeInterval?)
    /// 500 or any other unexpected non-2xx status.
    case serverError(statusCode: Int)
    /// Decoding failure or a non-HTTP response.
    case invalidResponse

    var userMessage: String {
        switch self {
        case .providerUnavailable, .rateLimited:
            return "Weather data is temporarily unavailable. Try again in a moment."
        case .validationRejected(let message):
            return message
        case .serverError:
            return "Something went wrong on the server."
        case .invalidResponse:
            return "Received an unexpected response from the server."
        }
    }

    /// True when retrying is likely to help: the provider, the server's
    /// request limit, or a server-side failure.
    var isTransient: Bool {
        switch self {
        case .providerUnavailable, .rateLimited:
            return true
        case .serverError(let statusCode):
            return (500...599).contains(statusCode)
        case .validationRejected, .invalidResponse:
            return false
        }
    }

    /// True for a 400: the request was refused, but a cached forecast for
    /// the location is still true and stays on screen.
    var isRequestRejection: Bool {
        switch self {
        case .validationRejected, .serverError(statusCode: 400):
            return true
        default:
            return false
        }
    }
}

// MARK: - The 400 backstop

extension APIError {

    private struct BackendErrorBody: Decodable {
        struct Item: Decodable {
            let path: String?
            let message: String
        }
        let errors: [Item]
    }

    /// Parses the uniform `{ errors: [{ path?, message }] }` envelope
    /// (ADR-0005 §6) and names the offending Activity via the path's index.
    /// Returns nil when the body doesn't match the envelope.
    static func validationRejection(body: Data, activityLabels: [String]) -> APIError? {
        guard let parsed = try? JSONDecoder().decode(BackendErrorBody.self, from: body),
              let first = parsed.errors.first else {
            return nil
        }
        if let path = first.path, let label = activityLabel(fromPath: path, labels: activityLabels) {
            return .validationRejected(message: "\"\(label)\" was rejected by the server: \(first.message)")
        }
        return .validationRejected(message: "The server rejected the request: \(first.message)")
    }

    /// "activities[2].thresholds.temp" → labels[2].
    private static func activityLabel(fromPath path: String, labels: [String]) -> String? {
        guard let open = path.range(of: "activities["),
              let close = path[open.upperBound...].firstIndex(of: "]"),
              let index = Int(path[open.upperBound..<close]),
              labels.indices.contains(index) else {
            return nil
        }
        return labels[index]
    }
}
