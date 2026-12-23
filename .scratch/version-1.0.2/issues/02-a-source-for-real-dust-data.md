# A source for real dust data

Type: research
Status: resolved

## Question

The app had a dust reading and it was retired because the data was not real. The owner ruled real dust data into version 1.0.2 (backlog item PR-066, `docs/post-release/items/PR-066-real-dust-data.yaml`).

Which data sources give an hourly dust forecast (or a close measure, such as PM10 or aerosol optical depth) for the UAE and for the rest of the world? For each: coverage, forecast length, update rate, price, licence and credit rules, and the shape of the data. Check first whether the current provider (Meteosource, see `docs/API_documentation/meteosource/README.md`) or Apple WeatherKit has it.

## Answer

Resolved 2026-12-23 by a research agent. Findings, the comparison table and sources: [research/02-a-source-for-real-dust-data.md](../research/02-a-source-for-real-dust-data.md).

- Best fit on data: Open-Meteo's air quality API (Copernicus CAMS data). It gives hourly `dust` (ground level), `pm10` and `aerosol_optical_depth` for the UAE as JSON. Commercial use needs a paid key; the price is not public.
- Runner-up: the current provider, Meteosource. Its air quality endpoint has `pm10` and `dust_550nm`, and its pricing page lists air quality on the plan at 29 dollars a month. One vendor and one key. Its dust field is for the whole air column, not the ground; `pm10` is the ground reading.
- Apple WeatherKit has no air quality data. OpenWeather has PM10 but no dust field. CAMS direct is free but gives gridded files, not JSON.
- A fact that shapes the next ticket: dust forecasts reach about 4 to 5 days (a live Open-Meteo call gave about 109 hours, then no value). The app's forecast is 7 days, so the last days would have no dust value.
- Not verified: Meteosource's air quality horizon, time step and extra cost (no key was used); Open-Meteo's commercial price.
