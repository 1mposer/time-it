# A source for real dust data (research for ticket 02)

Purpose: find which sources give an hourly dust, PM10 or aerosol forecast for the UAE, and what each costs.

| Source | Dust / PM10 forecast | Horizon and step | UAE | Update | Price and limits | Licence and credit | Fields |
|---|---|---|---|---|---|---|---|
| Meteosource `/air_quality` (current provider) | Yes: dust and PM10 [1][2] | Not stated on its pages (guess: CAMS-based, about 4-5 days) | Global [2] | Not stated | Standard plan ($29/month, 20,000 calls/day) lists air quality [2][3]. Extra cost not shown | Credit to Meteosource needed for commercial use (already in our notes) | `dust_550nm`, `dust_mixing_ratio_05`, `pm10`, `pm25`, `aerosol_550`, `air_quality` (1-6 index) [1] |
| Apple WeatherKit | No. Datasets listed have no air quality [4] | 10-day hourly weather only [4] | n/a | n/a | 500k calls/month included; 1M for $49.99 [4] | "Weather" trademark and legal link [4] | none |
| Open-Meteo Air Quality (CAMS) | Yes [5] | `forecast_days` up to 7; global model is 3-hourly, 5 days, 0.4 degree [5] | Global model covers it. Live test: hourly values, about 109 h, then `null` [6] | Global every 12 h [5] | Free: non-commercial only, 10,000/day. Commercial: paid, 1M calls/month on Standard; price not public [7] | CC BY 4.0 plus CAMS credit, link next to data [5][8] | `dust`, `pm10`, `aerosol_optical_depth` (hourly arrays) [5] |
| Copernicus CAMS direct (ADS) | Yes: dust AOD, PM10, dust mixing ratio [9] | 5 days, 0.4 degree, runs 00 and 12 UTC [9] | Global | 2 per day | Not stated on page; data is CC BY [9] | CC BY | gridded files, not JSON; we must build our own point extraction |
| OpenWeather Air Pollution | PM10 yes; dust not listed [10] | 4 days hourly [10] | Global [10] | Not stated | Free: 60/min, 1M/month; paid from $40/month [11] | ODbL, credit needed [11] | `main.aqi`, `components.pm10` |
| Google Air Quality API | Not stated for dust or PM10 [12] | 96 h hourly [12] | "100+ countries"; UAE not confirmed [12] | Not stated | Not verified | Not verified | Not verified |

## Best fit

Open-Meteo is the best fit on data. It gives `dust` (surface dust in ug/m3) and `pm10` as hourly JSON, for the UAE, from CAMS. I tested it live: values ran about 109 hours, then `null`. Our code must treat `null` as "no data". Commercial use needs a paid key, and the price is not public.

Meteosource is the runner-up. It already supplies our weather, so there is one vendor and one key. Its `/air_quality` has `dust_550nm` and `pm10`, and the Standard plan lists it. Its `dust_550nm` is optical depth for the whole column, not a ground reading. PM10 is the ground reading. Ask Meteosource for the horizon, the step and any extra cost. The owner is already emailing them about credit.

WeatherKit cannot help. OpenWeather has PM10 but no dust field. CAMS direct is free but needs gridded-file code.

## Not verified

- Meteosource air quality: horizon, time step, data source, update rate, extra cost. Its pages do not say. I could not call it (no key).
- Open-Meteo commercial price. Not shown on the pricing page.
- Open-Meteo, live test only: the exact hour count varies with run time.
- CAMS direct access cost and call limits.
- Google Air Quality: dust, PM10, UAE coverage, pricing.
- OpenWeather: update rate, and whether dust is hidden in PM10.

Sources:
[1] Meteosource OpenAPI export, `docs/API_documentation/meteosource/openapi.json` (`AirQuality_PointHourlyData`)
[2] https://www.meteosource.com/air-quality-api
[3] https://www.meteosource.com/pricing
[4] https://developer.apple.com/weatherkit/get-started/
[5] https://open-meteo.com/en/docs/air-quality-api
[6] Live call to air-quality-api.open-meteo.com, 2026-12-23
[7] https://open-meteo.com/en/pricing
[8] https://open-meteo.com/en/licence
[9] https://ads.atmosphere.copernicus.eu/datasets/cams-global-atmospheric-composition-forecasts
[10] https://openweathermap.org/api/air-pollution
[11] https://openweathermap.org/price
[12] https://developers.google.com/maps/documentation/air-quality/overview
