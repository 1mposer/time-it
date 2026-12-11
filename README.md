# Time it

**Tell **time it** the hours and weather your hobby needs. It tells you which days of the coming week are worth going out.**

Every outdoor hobby wants different weather. A cyclist cares about wind at 6am, a stargazer about cloud at midnight. Time it is an iPhone app where you write that down once as an Activity, and it rates each day of the forecast against it. A small Node server does the rating.

Time it is on the App Store for iPhone, iOS 17 and later. The privacy policy and support pages are at <https://1mposer.github.io/time-it-site/>.

## What it does

Time it checks hourly weather forecasts against the time **range** a user sets for each activity and rates each day's range Bad, Good, or Perfect. "Tomorrow, 7am-9am: perfect conditions for cycling."

Each day of the coming week gets one of three results:

| Result | Meaning |
|---|---|
| Perfect | A stretch of your hours where every limit holds. |
| Good | A stretch where your must-haves hold and a nice-to-have doesn't. |
| No good time | No hour in your range passes the must-haves. |

A rated day shows its best hours. Any day with hours left to judge also shows an Average out of 100, so you can compare Tuesday with Thursday without reading the forecast yourself.

The parts that were harder than they sound:

- Hours can cross midnight. Stargazing from 10pm to 2am counts as one night, not two half days.
- Clock times follow the place you're forecasting, not the phone's time zone.
- You can set limits on temperature, humidity, wind speed, rainfall, cloud cover, visibility and UV index. Moon phase shows alongside and can't carry a limit.
- You can keep up to ten Activities.
- There is no account and no sign-up. Use the phone's location or pick a city.

Notifications are optional. Turn them on and you get a morning summary of your best hours, plus an alert when today or tomorrow turns Perfect and the summary hasn't said so yet. No alert goes out between 10pm and 7am.

## How it works

1. The app sends your location and your Activities to `POST /api/v1/rating`. The server keeps no list of sports. Whatever you can describe with weather limits, it rates.
2. The server fetches a 7-day hourly forecast from Meteosource and caches it for 60 minutes. It rounds locations to two decimal places, so phones in the same cell of about a kilometre share one forecast.
3. It rates every hour inside your range against your limits, and keeps the longest Perfect stretch of each day. A day with no Perfect hours falls back to its longest Good stretch.
4. The app draws the result.

With notifications on, the phone also saves a snapshot of your Activities and home location on the server. A job runs every hour, rates each snapshot with the same engine, and sends the summary and the alerts through Apple's push service.

## What the server stores

Rating a forecast writes nothing to the database. The app rounds your location to two decimal places, about 1 km, before it leaves the phone.

With notifications on, the server keeps one row per install. It holds a random code the app generates, the push token, your Activities, your rounded home location, the time zone the server works out from it, and a few timestamps. It also keeps a record of which Perfect days it has already told you about, and clears that after about two days. Turning notifications off removes the push token and keeps the rest.

Feedback sent from Settings is stored as the message, which of the two forms it came from, the app version, build number, iOS version and the same install code, whether or not notifications are on.

No name, email or account sits behind the code. "Delete my data" in Settings erases every row stored under it.

## Run the server

```bash
cp .env.example .env   # set API_KEY (Meteosource) and DATABASE_URL (Postgres)
npm install
npm run dev            # http://localhost:3000
npm test
```

You need Node 22 and a Postgres database you can reach. The server creates its tables at boot and exits if it can't connect. The APNs keys in `.env.example` matter only when a push goes out.

Ask it for a rating:

```bash
curl -X POST localhost:3000/api/v1/rating -H 'Content-Type: application/json' \
  -d '{"lat":51.51,"lon":-0.13,"activities":[{"id":"ride","label":"Cycling","displayMetrics":["temp","windSpeed"],"thresholds":{"temp":{"min":8,"max":26,"required":true},"windSpeed":{"max":20,"required":false}},"window":{"startHour":6,"endHour":10}}]}'
```

## API

```
GET    /health                          liveness check
POST   /api/v1/rating                   forecast and per-day ratings for the Activities in the body
PUT    /api/v1/devices/:deviceId        save a phone's notification snapshot
DELETE /api/v1/devices/:deviceId        turn notifications off, keep the row
DELETE /api/v1/devices/:deviceId/data   erase everything stored for that install
POST   /api/v1/feedback                 suggestion inbox
```

The rating response, trimmed:

```json
{
  "forecastStart": "2026-06-10T04:00:00Z",
  "timezone": "Europe/London",
  "activities": [
    {
      "activityId": "ride",
      "label": "Cycling",
      "displayMetrics": ["temp", "windSpeed"],
      "days": [
        { "dayIndex": 0, "rating": "perfect", "startIndex": 1, "endIndex": 5, "duration": 4, "score": 88 },
        { "dayIndex": 1, "rating": null, "score": 34 }
      ]
    }
  ],
  "hours": [
    { "index": 0, "temp": 14, "humidity": 62, "windSpeed": 11, "rainFall": 0, "cloudCover": 20, "visibility": 10, "uV": 0 }
  ]
}
```

`startIndex` and `endIndex` point into `hours`, and the end is exclusive. `forecastStart` is the time of `hours[0]` in UTC. Convert it with `timezone`, the forecast location's zone, to get local clock times. A day with no qualifying hours has `rating: null` and no indices. `hours` runs up to 168 entries, and each one carries more fields than shown. Six of them, `darkness`, `douglasScale`, `swellHeight`, `swellLength`, `tide` and `seaWarning`, are placeholders that read 0 or false until their data sources exist. A request that uses one of them gets a 400.

Every error has the same body, `{ "errors": [ { "message" } ] }`. A validation 400 lists each invalid field and adds its `path`. A 502 means the weather provider failed, so retry. Per-client rate limits answer 429 with `Retry-After` only when `RATE_LIMIT_MODE=enforce`. The default, `observe`, logs and lets the request through.

## Build the app

Open `ios/TimeIt/TimeIt.xcodeproj` in Xcode and run the `TimeIt` scheme. The app is SwiftUI with no third-party packages. A Debug build calls `http://localhost:3000`, so start the server first and use the simulator. A Release build calls the hosted server. The UI tests swap in a mock rating service that exists only in Debug builds, so they need no network.

## Files

```
app.js               entry point: database, HTTP listener, hourly jobs
cli.js               prints one live evaluation, for manual checks
railway.json         hosting config
src/server.js        the Express app, rate limits, health check
src/routes/          rating, device and feedback routes with their validation
src/weather/         Meteosource adapter, parsing, time zones
src/decision/        the rating engine and the Average
src/services/        the shared forecast cache
src/jobs/            morning summary and Perfect alert
src/notifications/   Apple push
tests/               server tests, run with npm test
ios/TimeIt/          the SwiftUI app with its unit and UI tests
.github/workflows/   CI for the server tests
```

## Credits

Weather data by [Meteosource](https://www.meteosource.com).

## License

All rights reserved. The code is public for portfolio and review. See [LICENSE](LICENSE).
