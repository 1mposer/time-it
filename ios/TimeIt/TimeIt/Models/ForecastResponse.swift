import Foundation

/// Top-level response of `POST /api/v1/rating`.
/// Wire contract: CLAUDE.md "API response contract" (ADR-0004).
struct ForecastResponse: Decodable {
    /// ISO 8601 UTC with a `Z` suffix — the instant of `hours[0]`.
    let forecastStart: String
    /// The forecast location's IANA zone. All clock times and day labels
    /// render in this zone, never the device zone.
    let timezone: String
    /// One entry per requested activity, echoed in request order.
    let activities: [ActivityRating]
    /// Provider-determined length, up to 168 — always read `hours.count`.
    let hours: [HourlyWeather]
}

extension ForecastResponse {
    /// This response with each Activity's name taken from the user's own
    /// list. The server only echoes the name it was sent, so a cached
    /// forecast can carry a name the user has since changed; the stored name
    /// is the truth. An Activity not in `authoredActivities` keeps its name.
    func relabelled(from authoredActivities: [AuthoredActivity]) -> ForecastResponse {
        let currentLabelById = Dictionary(authoredActivities.map { authoredActivity in (authoredActivity.id, authoredActivity.label) },
                                          uniquingKeysWith: { first, _ in first })
        let relabelledActivities = activities.map { rating in
            guard let currentLabel = currentLabelById[rating.activityId],
                  currentLabel != rating.label else { return rating }
            return ActivityRating(activityId: rating.activityId,
                                  label: currentLabel,
                                  displayMetrics: rating.displayMetrics,
                                  days: rating.days)
        }
        return ForecastResponse(forecastStart: forecastStart,
                                timezone: timezone,
                                activities: relabelledActivities,
                                hours: hours)
    }
}

/// One activity's evaluation result. `days.count` is per-activity
/// (7/8 diurnal, one shorter nocturnal) — never hardcode 7.
struct ActivityRating: Decodable, Identifiable {
    let activityId: String
    let label: String
    let displayMetrics: [String]
    let days: [Day]

    var id: String { activityId }
}

/// Wire verdict of a day bucket: `"perfect" | "good" | null`. Tolerant-decoder
/// posture (2026-07-12 hardening): an unrecognized verdict string decodes to
/// `.unknown` — the decode never fails, and an unknown verdict renders like a
/// null day (no qualifying Window; never favorable on a verdict this build
/// doesn't understand).
enum Rating: Equatable {
    case perfect
    case good
    case unknown(String)

    init(wire: String) {
        switch wire {
        case "perfect": self = .perfect
        case "good": self = .good
        default: self = .unknown(wire)
        }
    }

    /// The verdicts this build understands as a qualifying Window.
    var isQualifying: Bool { self == .perfect || self == .good }
}

/// One day-bucket's best Window. `startIndex`/`endIndex` are GLOBAL indices
/// into `hours[]` (half-open, `endIndex` exclusive); the keys are absent from
/// the JSON when `rating` is null.
struct Day: Identifiable {
    let dayIndex: Int
    let rating: Rating?
    let startIndex: Int?
    let endIndex: Int?
    let duration: Int?
    /// ADR-0011 day score — an integer 1...100, or nil when the bucket holds
    /// no window hours. Additive and OPTIONAL on the wire: absent, null, or
    /// any non-integer decodes to nil (the 2026-07-12 hardening posture —
    /// nothing about this field may ever fail the decode). Independent of
    /// `rating`: a rating-null day still carries a real low score, so never
    /// gate reading it on `hasWindow`.
    let score: Int?

    var id: Int { dayIndex }

    /// Explicit so the existing `Day(...)` call sites (fixtures, mock
    /// service, the editor's review preview) keep compiling unchanged.
    init(dayIndex: Int,
         rating: Rating?,
         startIndex: Int? = nil,
         endIndex: Int? = nil,
         duration: Int? = nil,
         score: Int? = nil) {
        self.dayIndex = dayIndex
        self.rating = rating
        self.startIndex = startIndex
        self.endIndex = endIndex
        self.duration = duration
        self.score = score
    }

    /// A qualifying Window exists. `nil` and `.unknown` both render the
    /// no-window state — check this, never `rating != nil`.
    var hasWindow: Bool { rating?.isQualifying == true }

    var ratingDisplay: String {
        switch rating {
        case .perfect: return "Perfect"
        case .good: return "Good"
        default: return "No Window"
        }
    }
}

/// Decoder in an extension so the synthesized memberwise initializer stays
/// available for tests/fixtures (the HourlyWeather pattern).
extension Day: Decodable {
    private enum CodingKeys: String, CodingKey {
        case dayIndex, rating, startIndex, endIndex, duration, score
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        dayIndex = try container.decode(Int.self, forKey: .dayIndex)
        rating = (try container.decodeIfPresent(String.self, forKey: .rating)).map(Rating.init(wire:))
        startIndex = try container.decodeIfPresent(Int.self, forKey: .startIndex)
        endIndex = try container.decodeIfPresent(Int.self, forKey: .endIndex)
        duration = try container.decodeIfPresent(Int.self, forKey: .duration)
        // `try?` (not `try`) on purpose: a string, a fractional number, an
        // object — anything that is not an integer — becomes nil instead of
        // throwing. ADR-0011's client rule: this field can never fail a decode.
        // An integer OUTSIDE the contract's 1...100 is contract-violating, so
        // it degrades to nil (the empty ring) rather than drawing a raw 0 or
        // 999 — the 2026-08-29 `.unknown` precedent: an unrecognized value
        // renders as the safe state, never as itself.
        let rawScore = try? container.decodeIfPresent(Int.self, forKey: .score)
        score = rawScore.flatMap { (1...100).contains($0) ? $0 : nil }
    }
}
