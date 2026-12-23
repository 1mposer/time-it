# HealthKit with no screen: what Apple's rules say (researched 2026-12-23)

Purpose: decide if an app may ship HealthKit groundwork with no Health screen in a small update.

## 1. May an app ask for Health access with no screen using the data?
No rule says "yes" outright. Three rules point to "no, not yet".
- 5.1.1(iii): "Apps should only request access to data relevant to the core functionality of the app and should only collect and use data that is required to accomplish the relevant task."
- 2.5.1: "HealthKit should be used for health and fitness purposes and integrate with the Health app." Apps must "indicate that integration in their app description."
- 5.1.1(ii): "Ensure your purpose strings clearly and completely describe your use of the data."

Source: [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)

## 2. What must be in the build
- Entitlement `com.apple.developer.healthkit` (the HealthKit capability), plus `NSHealthShareUsageDescription` for reads. These are from general knowledge; the Apple doc pages returned no body text (see Not verified).
- A purpose string must name the specific feature, give a concrete example, be one active sentence, and be localized if the app is localized. Source: [Purpose strings](https://developer.apple.com/help/app-review/guideline-reference/5-1-1-purpose-strings)
- 5.1.3(i): "You must disclose the specific health data that you are collecting from the device." Source: [Guidelines](https://developer.apple.com/app-store/review/guidelines/)
- Store description must say the app integrates with Health (2.5.1 above). Reviewers also look for HealthKit features labelled in the UI (forum reports, point 4).

## 3. App Privacy answers and privacy policy
- "Health" data type covers HealthKit data. Source: [App privacy details](https://developer.apple.com/app-store/app-privacy-details/)
- "Collect" means sending data off the device and keeping it longer than needed to serve the request. Quote: "Data that is processed only on device is not 'collected' and does not need to be disclosed in your answers." If you derive data and send it off device, that is judged separately. Same source.
- So if step counts never leave the phone, no Health answer is needed in App Privacy.
- The privacy policy rule (5.1.1(i)) says it must identify what data the app collects and how it is used. Whether an on-device-only read must still be named in the policy is not stated. Guess: name it anyway; it costs one sentence.
- Never use HealthKit data for ads, marketing or data mining (5.1.2(vi), 5.1.3(i), 2.5.18). Never store personal health information in iCloud (5.1.3(ii)).

## 4. Known rejection reasons that fit
Developer-reported on Apple forums, not official policy:
- 2.5.1: binary references HealthKit but no primary feature needs health data. Fix told by Apple: remove the HealthKit keys and API calls. [Thread](https://developer.apple.com/forums/thread/700916), [thread](https://developer.apple.com/forums/thread/803775)
- 2.5.1: HealthKit use not clearly identified in the UI or description. [Thread](https://developer.apple.com/forums/thread/698081)
- Third-party SDKs that reference HealthKit also trigger it. [Thread](https://developer.apple.com/forums/thread/762128)

## 5. Smallest allowed form and safest alternative
- Smallest form Apple's text supports: capability, purpose string, and a visible feature that reads steps, described in the store text. With no screen, this is a likely 2.5.1 rejection (guess, based on point 4).
- Safest: ship version 1.0.2 with no HealthKit capability, keys or API calls. Add all of it in the version that shows steps. Prepare only code that does not link HealthKit.

## Not verified
- The Apple HealthKit docs pages (setting up, protecting privacy) returned no body text. Entitlement and key names come from general knowledge.
- No Apple text says that asking for access with no feature is banned. The conclusion rests on 5.1.1(iii) and forum reports.
- Whether the privacy policy must name on-device-only reads.
