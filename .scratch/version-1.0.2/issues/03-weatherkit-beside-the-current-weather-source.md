# WeatherKit beside the current weather source

Type: research
Status: resolved

## Question

The owner ruled Apple WeatherKit as a second weather source into version 1.0.2 (backlog item PR-039, `docs/post-release/items/PR-039-weatherkit-second-provider.yaml`; an older note is `docs/issues/completed/handoff-weatherkit-provider-abstraction.md`).

What does it take to call WeatherKit from the Node server? Cover: the REST API and its key, the call limits and price, which of the app's readings it has (and which it lacks), forecast length and hourly detail, and Apple's credit rules (the Apple Weather mark and the legal link) with what they force onto the app's screens.

## Answer

Resolved 2026-12-23 by a research agent. Findings and sources: [research/03-weatherkit-beside-the-current-weather-source.md](../research/03-weatherkit-beside-the-current-weather-source.md).

- Data: WeatherKit's hourly forecast goes 10 days and has the server's readings except an hourly moon reading (moon phase is daily, with 8 values against the server's 4). The answer carries no time zone field. Units differ: humidity and cloud cover are fractions, visibility is in metres.
- Cost: 500,000 calls a month come with the developer membership. Paid steps start at 49.99 US dollars for 1 million.
- Credit: the Apple Weather mark and the legal link must show wherever Apple's data is displayed. An exception exists for value-added products, but ratings shown beside raw values may not qualify (the agent's reading). Apple does not say where on the screen they go.
- Terms: Apple allows only temporary, limited caching. The server's 60-minute cache may be a risk.
- Not verified: coverage of the UAE, a real response, the token lifetime limit, whether mixing with another provider is allowed, use in push notifications.
