# What the HealthKit connection does in 1.0.2

Type: grilling
Status: resolved
Blocked by: 01

## Question

The owner's words: "no screens for this release but hooking it up now for the addition of steps in the dashboard."

Given Apple's rules (ticket 01): what exactly is built in 1.0.2, when is the person asked for Health access, does any Health data leave the phone, and what changes in the privacy posture (ADR-0010) and the App Privacy answers? Or does the answer to ticket 01 move the whole item to the version that has the steps screen?

## Answer

Resolved 2026-12-23 by the owner in a grilling session.

- **What is built in 1.0.2:** nothing. The 1.0.2 build holds no HealthKit capability, no access question and no Health code. The reason: Apple's reviewers reject a build that refers to HealthKit when no feature on a screen uses it (ticket 01), and a rejection would hold every small item of 1.0.2.
- **Where the connection is built:** on its own branch. The owner asked: "can we not create it on a seperate branch and merge it once we are ready?" Yes: a branch that is not merged is not in the build Apple reviews.
- **When the branch starts:** after the owner approves the steps screen in Figma. The screen decides when the app asks for Health access and what it reads.
- **When it merges:** together with that screen, in the version that shows steps on the dashboard. No version is set.
- **Privacy and store in 1.0.2:** no change to the privacy posture (ADR-0010), the App Privacy answers or the store text.
- **Left for the plan of the steps version:** whether step counts leave the phone, and what the privacy policy and the store description then say.
- **Backlog:** a new item, "Steps on the dashboard, read from Apple Health" (PR-091), priority High by the owner, no version set.
