# How real dust comes back in 1.0.2

Type: grilling
Status: resolved
Blocked by: 02

## Question

Given the sources found (ticket 02): does dust come back as a reading people can choose and set a limit on, under which name, and in which order do the server and the app ship it? Old app builds must not break, and stored activities that hold the retired dust reading must behave correctly.

## Answer

Resolved 2026-12-23 by the owner in a grilling session. His choices are under Comments.

- **What comes back:** the yes/no reading "Dust Alert", with the same name. A person turns it on, and a dusty hour fails. There is no number to set.
- **Source:** Meteosource, the current weather provider, through its air quality address. The reading used is PM10, its ground-level value for coarse particles. No new vendor and no new key.
- **What counts as dusty:** an hour whose PM10 is above the UAE's official daily limit. The value (150 micrograms per cubic metre, from memory) is confirmed from the official source during the build. The limit is applied to each hour. Known risk, accepted by the owner: the provider's numbers come from a forecast model and read low (Dubai showed 11 to 45 on 2026-12-23), so Dust Alert may trigger rarely.
- **Days with no dust value:** the dust forecast reaches about 4.5 days of the app's 7. No value means the hour fails, the same rule as UV. An activity with Dust Alert on shows no rating on the last 2 to 3 days, and the dust reading shows a dash there.
- **Order:** the server ships first. It fetches dust, sends the value with each hour and accepts Dust Alert again. The released builds ignore that value, so nothing changes for people. The app then offers Dust Alert in version 1.0.2.
- **Release:** version 1.0.2 waits for Dust Alert on both sides. This is an exception to the release rule on the map, by the owner's choice.
- **What it needs first:**
  1. A Figma frame for the app part: the Dust Alert tile, and the dash on days with no dust value. It waits for the ticket "The Figma rules every agent follows" (14).
  2. The official limit value, confirmed from its source.
  3. A server change, then the app change.
- **Technical calls (Claude's, the owner agreed):**
  - The internal name stays `dustAlert`. Old test builds that still send it work again, now on real data.
  - The released app (builds 13 and 15) already deleted the old dust limit from saved activities. It does not come back by itself. The person turns Dust Alert on again. An activity that was parked because dust was its only limit stays parked until then.
  - A stored snapshot on the server that still holds the old dust limit is judged on real data once the server part is live. The server's step that drops the retired reading ends at the same time.
  - In the 1.0.2 app the dust value becomes "yes, no, or unknown". Today a missing value reads as "no dust".
  - Each location costs one more provider call per hour, inside the plan's 20,000 a day. The exact effect on the hourly call budget is a build detail.

## Comments

**2026-12-23, the owner, during the grilling (his choices, each from a list of options).**

1. Form: "Yes/no Dust Alert". Not a number with a limit, not named levels.
2. Source: "Meteosource". Not Open-Meteo.
3. Days with no dust value: "No value, no rating".
4. Order: "1.0.2 waits for dust". The option text said that this breaks the release rule; he chose it.
5. Cut-off: "Use the official limit". The recommended option was a data check first; he chose the official limit with no data check.
6. He confirmed the full ruling and Claude's technical calls: "Yes, write it".

**Facts found on 2026-12-23.**

- Live call to Meteosource `/api/v1/standard/air_quality` for Dubai with the present key: HTTP 200. 109 hourly entries (2026-12-23 16:00 to 2026-12-28 04:00 local), step 1 hour, no empty values. Fields per hour include `pm10` (micrograms per cubic metre), `dust_550nm` (optical depth of the whole air column, no unit), `dust_mixing_ratio_05` (kg per kg) and `air_quality` (index 1 to 6). Units are in the vendor's OpenAPI file, not in the answer. Not checked: other days and other places.
- No record in the docs that Meteosource answered the owner's question about a dust value, or that it was asked. The call works on the present plan; whether the plan includes it by contract is not confirmed.
- App: the list of readings is built into the app (`StaticMetricCatalog`), so a reading cannot appear without an app update. The hourly decoder ignores keys it does not know and reads a missing `dustAlert` as false. The removal of the old dust limit rewrites saved data once per install; builds 13 and 15 have it. The yes/no reading code is still in the app (limit shape, hour check, chip text "Dust" / "No dust").
