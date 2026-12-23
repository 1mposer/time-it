# What the WeatherKit work in 1.0.2 is

Type: grilling
Status: resolved
Blocked by: 03

## Question

"Second weather source" can mean several things: a fallback when the first source fails, a second set of readings to compare, or hidden groundwork with no change people see.

Which one is the 1.0.2 work, what is its smallest shippable form, and does it need an app change or only a server change? The release rule applies: it goes in only if ready.

## Answer

Resolved 2026-12-23 by the owner in a grilling session. His words are under Comments.

- **What it is:** hidden groundwork on the server only. No person sees Apple's data in 1.0.2.
- **Done line:** a working reader, switched off. The server gets the code that reads Apple's weather into its own format, proven by tests on a saved real answer from Apple. It stays switched off on the live server.
- **What it needs first, in this order:**
  1. The check, as the first step of the build and not of planning. The owner makes a WeatherKit key (a key file and a Services ID in the Apple developer account). An agent then calls Apple for a UAE point and records: the UAE served or not, the time Apple gives until its data is no longer valid, and how far the hourly forecast reaches. The key stays on the machine, outside the repo.
  2. A short design record for a second weather source (the backlog item asks for it before the reader). It settles, among others, the server's own time zone lookup, because Apple's answer has no zone name.
  3. The reader and its tests.
- **If the check fails:** if Apple does not serve the UAE, the item stops and returns to the backlog with that finding. If Apple's data stays valid for less than 60 minutes, the Apple reader keeps each answer only for Apple's time; the cache of the current source does not change.
- **Release:** server only, so it never holds the app release. If it is not ready on release day it moves to the next version.
- **What it does not touch:** no app change, no store text change, no App Privacy answer change. The weather data credit item (PR-061) stays out of 1.0.2.
- **Left for a later version:** use of the reader as a fallback when the first source fails, with Apple's credit on the screens. That is a plan of its own.

## Comments

**2026-12-23, the owner, during the grilling (logged at his word).**

1. The 1.0.2 work is hidden groundwork on the server only. No person sees Apple's data. His words: "I choose A, but before building, we need to verify that apple serves the uae and or allows or 60 min cache".
2. The check is one real call to Apple with a WeatherKit key that the owner makes (a key file and a Services ID in the Apple developer account). An agent then makes two calls for a UAE point and records the results. The check is the first step of the build. It is not done during planning. His words: "this cannot happen now while we are wayfinding and planning. it happens when we start building."

Facts found for the check (Apple's documentation pages, read 2026-12-23):

- The availability address (`GET /api/v1/availability/{latitude}/{longitude}`, with a required `country` code) returns the data sets Apple has for a location.
- Each answer's metadata has a required `expireTime`: "The time when the weather data is no longer valid." Apple's pages give no cache rule beyond this; the agreement says only "temporary and limited".

**2026-12-23, the owner, third ruling.** The done line for 1.0.2 is the working reader, switched off: the check, then a short design record, then the code that reads Apple's weather into the server's own format, proven by tests on a saved real answer from Apple, and switched off on the live server.
