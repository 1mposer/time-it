# HealthKit with no screen: Apple's rules

Type: research
Status: resolved

## Question

The owner wants Apple's HealthKit connected in version 1.0.2 with no screens, so that steps can be added to the dashboard in a later version.

What do Apple's rules require of an app that uses HealthKit? Cover: the App Review guidelines for HealthKit, the entitlement and the usage text, what the App Privacy answers and the privacy policy must say, and whether an app may ask for Health access when no screen shows Health data. State what the smallest allowed form of "connected" is.

## Answer

Resolved 2026-12-23 by a research agent. Findings and sources: [research/01-healthkit-with-no-screen-apple-rules.md](../research/01-healthkit-with-no-screen-apple-rules.md).

- No Apple rule bans HealthKit with no screen in plain words. Three App Review guidelines point against it: 5.1.1(iii) (ask only for data the app's core function needs), 2.5.1 (HealthKit must be used for health and fitness, work with the Health app, and be named in the store description) and 5.1.1(ii) (the purpose text must describe the real use).
- Developers report rejections under 2.5.1 when a build refers to HealthKit and no feature uses it. These are forum reports, not Apple policy.
- Safest form: version 1.0.2 ships with no HealthKit capability, keys or calls. All of it is added in the version that shows steps. Code that does not link HealthKit can be prepared earlier.
- If step counts never leave the phone, the App Privacy answers need no Health entry (Apple: data processed only on the device is not "collected").
- Not verified: Apple's HealthKit documentation pages gave no text, so the entitlement and key names are from general knowledge. Whether the privacy policy must name a read that stays on the phone is not stated.
