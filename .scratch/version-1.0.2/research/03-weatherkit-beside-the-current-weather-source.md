# WeatherKit as a second weather source: what the server needs and what Apple forces onto the app

Purpose: answer ticket 03 from Apple's own pages. Checked 2026-12-23.

## 1. Signing requests
- Apple Developer account: create a WeatherKit **key** (download the `.p8` file) and a **Services ID**. Both are in Certificates, Identifiers & Profiles. [Auth page](https://developer.apple.com/documentation/weatherkitrestapi/request-authentication-for-weatherkit-rest-api)
- The server builds its own JWT, signed with ES256. Other algorithms give 401. Same page.
- Header: `alg` = ES256, `kid` = 10-char key ID, `id` = `TeamID.ServiceID`. Payload: `iss` = Team ID, `sub` = Service ID, `iat`, `exp`. Only these claims. Same page.
- Send it as `Authorization: Bearer <token>` to `https://weatherkit.apple.com/api/v1/weather/{language}/{lat}/{lon}`. Same page and [endpoint page](https://developer.apple.com/documentation/weatherkitrestapi/get-api-v1-weather-_language_-_latitude_-_longitude_).
- Apple says to keep the key off clients. The server holds it. Same page.

## 2. Limits and price
- Membership includes 500,000 calls a month. Paid steps: 1M US$49.99, 2M $99.99, 5M $249.99, 10M $499.99, up to 200M $9,999.99. Unused calls do not roll over. [Apple WeatherKit page](https://developer.apple.com/weatherkit/get-started/)
- A paid plan replaces the included calls. [Program agreement, Attachment 9](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/)

## 3. Data
- Hourly forecast runs 10 days. [Apple WeatherKit page](https://developer.apple.com/weatherkit/get-started/) The request default is 24 hours or the daily length; `hourlyStart` and `hourlyEnd` set the range. [Endpoint page](https://developer.apple.com/documentation/weatherkitrestapi/get-api-v1-weather-_language_-_latitude_-_longitude_)
- Hourly fields ([HourWeatherConditions](https://developer.apple.com/documentation/weatherkitrestapi/hourweatherconditions)):
  - Has: `temperature` (C), `humidity` (0 to 1), `windSpeed` (km/h), `precipitationAmount` (mm), `precipitationChance`, `cloudCover` (0 to 1), `visibility` (metres), `uvIndex`.
  - Units differ from the server's: fractions, not percent; metres, not km (a guess: Meteosource units are not checked here).
- Lacks hourly: **moon**. The moon phase exists only in the daily forecast (`moonPhase`, 8 values, plus sunrise and sunset). [DayWeatherConditions](https://developer.apple.com/documentation/weatherkitrestapi/dayweatherconditions), [MoonPhase](https://developer.apple.com/documentation/weatherkitrestapi/moonphase). The server would join it per day, as it does now. The server's moon labels are 4 quarters; Apple has 8 values, so a mapping is needed.
- Time zone: the response has no zone field. `timezone` is an input only, used to roll hours into days. The server would need its own zone lookup. Same endpoint page.
- Missing UV in daylight: no rule is stated on the page.

## 4. Credit rules
- If the app shows Apple weather data, it must clearly show the Apple Weather mark and the legal link to the data sources page. [Apple WeatherKit page](https://developer.apple.com/weatherkit/get-started/)
- Exception: "value-added products", data derived so the original cannot be recovered. These need only a source line "Weather" and a note that Apple data was modified. Same page.
- Apple's pages do not say whether ratings from server-derived data count as value-added. The agreement defines value-added as transformed so nobody can discover the original data (Attachment 8, 1.2). Ratings with an hourly chart of raw values may not qualify. This is a reading, not Apple's ruling.
- Apple does not say which screen must carry the mark. Developer forum questions on this have no official answer. [Forum thread](https://developer.apple.com/forums/thread/709468)
- If the app uses WeatherKit for real-time guidance, the end-user license needs Apple's accuracy notice (Attachment 8, 2.2). The app must not be marketed for emergency use (1.3).

## 5. Terms that limit use
All from [Attachment 8 of the agreement](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/):
- Caching or storing: not allowed beyond "temporary and limited" use to improve performance, unless the documentation allows more (1.6). The server's 60-minute cache and the 6-hour stale serving may be a risk. Apple gives no number.
- No bulk downloads, and no secondary or derived database of the data (1.5).
- Access only through the WeatherKit APIs (1.4).
- Mixing with another provider: no clause found.
- Push notifications: no clause found. Derived text in a push is not addressed.
- Apple may suspend access on a violation (3.2).

## Not verified
- Whether the UAE is served (needs the availability call with a key).
- A real hourly response (no key), and the hard cap on `hourlyEnd`.
- Token lifetime limit (not stated on the page).
- Whether ratings count as value-added, and the exact placement of the mark.
- Whether the server's cache and push text are allowed.
- Apple's page text was read through its documentation data feed, not a browser.
