import Combine
import CoreLocation
import Foundation

@MainActor
final class DashboardViewModel: ObservableObject {
    @Published private(set) var forecast: ForecastResponse? {
        didSet {
            // One deriver per forecast (ROADMAP build-10 deferral 8): rebuilt
            // only when the instant or zone changes — a merged single-Activity
            // reply shares both, so it keeps the deriver.
            guard forecast?.forecastStart != oldValue?.forecastStart
                    || forecast?.timezone != oldValue?.timezone else { return }
            timeDeriver = forecast.flatMap { TimeDeriver(forecastStart: $0.forecastStart, timezone: $0.timezone) }
        }
    }
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    /// True when no location could be resolved — the dashboard shows the
    /// no-location empty state.
    @Published private(set) var hasNoLocation = false
    /// Header label for the active location (city name, the town found for
    /// the phone's position, "Current location" until that is known, or the
    /// cached name); nil when none resolved.
    @Published private(set) var activeLocationName: String?
    /// What the app knows about its own location — permission, town, and
    /// whether it is still being found — for the Location screen, Settings'
    /// Home row and the city search. Kept up to date here, so those screens
    /// change while they are open (`refreshLocationStatus`).
    let locationStatus: LocationStatus
    /// Town lookups started and not yet ended. A count, because the resolver
    /// answers a second ask for a position already being looked up at once.
    private var townLookupsRunning = 0
    /// The position whose town lookup ended without a name (it failed, or
    /// the place has no town). Lets the status stop saying "Finding…".
    private var townLookupFailedCoordinate: CLLocationCoordinate2D?
    /// The one-time "home runs on a different clock" alert body; nil = no
    /// alert. Set after a successful home-location fetch whose zone's wall
    /// clock differs from the device's.
    @Published private(set) var timezoneWarning: String?

    /// True when the last failure is retryable (502, 429, 5xx, unreachable
    /// server) rather than a rejected request (400).
    private(set) var isTransientError = false

    /// The failure copy when the server can't be reached at all.
    static let unreachableMessage = "Can't reach Time it right now. Check your connection and try again."
    /// The longest a server's `Retry-After` may hold back the next POST, so
    /// a bad header can never strand Try Again.
    static let retryAfterCap: TimeInterval = 600
    /// No /rating POST is sent before this instant — set from a 429's
    /// `Retry-After`. Meanwhile a load behaves as the same 429 again.
    private var retryNotBefore: Date?

    private let api: RatingFetching
    private let locationProvider: LocationProviding
    /// Names the phone's own position (the town). Nil = never looked up: the
    /// header keeps "Current location". Only the app passes a real one, so
    /// no test ever reaches Apple's geocoder by accident.
    private let townNames: CurrentTownNameResolver?
    /// The device's own zone (injected for tests) — the warning and the
    /// header clock compare against it; CoreLocation is never involved.
    private let deviceTimeZone: TimeZone
    /// The one clock the dashboard / detail / card path reads to decide
    /// which hours have passed. `Date.init` in the app; a UI-test mock run
    /// pins it with `UITEST_NOW=<ISO8601>` (see `TimeItApp.makeViewModel`).
    let now: () -> Date
    /// Shared with views so they mutate the same store requests are built from.
    let store: ActivityStore
    /// Shared with the city-picker sheet for the same reason as `store`.
    let preferences: PreferencesStore
    /// The passed-day memory (lane RETHINK): retained morning results and
    /// the overlay / hours-over dismissals, per Activity per local date.
    let passedDays: PassedDayStore
    private var cancellables: Set<AnyCancellable> = []
    /// Monotonic guard — only the newest in-flight load may publish its result.
    private var loadGeneration = 0
    /// Coordinate of the last POST; a new GPS fix reloads only when it moves
    /// meaningfully. nil = no POST yet, so any first fix triggers a load.
    private var lastFetchedCoordinate: CLLocationCoordinate2D?
    /// The last /rating response on disk (lane CACHE, owner 2026-11-11):
    /// launch, foreground return and re-entry are served from it while fresh.
    private let cache: ForecastCache
    /// Device-clock instant of the drawn forecast's full fetch — the
    /// "Updated 10:43" text (the open Refresh button's VoiceOver value). Nil
    /// with no forecast.
    @Published private(set) var lastUpdated: Date?
    /// True once a requested fix failed and none has landed since — with
    /// no location resolved, the empty first screen offers the location
    /// buttons instead of waiting on a fix that may never come (#19).
    @Published private(set) var locationFailed = false
    /// The pause before the one retry a failed fix earns (10 s in the app;
    /// injected so tests don't wait in real time).
    private let locationRetryWait: () async -> Void
    /// One retry per foreground: a failure spends it, only a return to the
    /// foreground restores it — so failure → retry → failure never loops.
    private var locationRetryAvailable = true
    private var locationRetryTask: Task<Void, Never>?

    nonisolated static func tenSeconds() async {
        try? await Task.sleep(nanoseconds: 10_000_000_000)
    }

    /// Where the location chain resolved: home → GPS → last-resolved cache.
    private enum ActiveLocation {
        case home(SavedLocation)
        case gps(CLLocationCoordinate2D)
        case cached(SavedLocation)

        var coordinate: CLLocationCoordinate2D {
            switch self {
            case .home(let saved), .cached(let saved):
                return CLLocationCoordinate2D(latitude: saved.lat, longitude: saved.lon)
            case .gps(let coordinate):
                return coordinate
            }
        }

        var displayName: String {
            switch self {
            case .home(let saved):
                return saved.name
            case .gps:
                return LocationScreenCopy.currentLocationFallbackValue
            case .cached(let saved):
                return saved.name.isEmpty ? "Last known location" : saved.name
            }
        }

        /// What a successful fetch persists; a GPS fix has no place name, so
        /// it saves an empty one.
        var savedLocation: SavedLocation {
            switch self {
            case .home(let saved), .cached(let saved):
                return saved
            case .gps(let coordinate):
                return SavedLocation(name: "", lat: coordinate.latitude, lon: coordinate.longitude)
            }
        }
    }

    /// Wires the reactive reloads (store/home changes, meaningful GPS moves,
    /// permission grants). Shared singletons are resolved inside the body —
    /// default arguments would evaluate in the caller's context.
    init(api: RatingFetching = APIClient.shared,
         locationProvider: LocationProviding? = nil,
         store: ActivityStore? = nil,
         preferences: PreferencesStore? = nil,
         cache: ForecastCache? = nil,
         passedDays: PassedDayStore? = nil,
         townNames: CurrentTownNameResolver? = nil,
         deviceTimeZone: TimeZone = .current,
         now: @escaping () -> Date = Date.init,
         locationRetryWait: @escaping () async -> Void = DashboardViewModel.tenSeconds) {
        self.api = api
        self.townNames = townNames
        self.locationRetryWait = locationRetryWait
        self.locationStatus = LocationStatus()
        self.cache = cache ?? ForecastCache.standard()
        self.deviceTimeZone = deviceTimeZone
        self.now = now
        self.locationProvider = locationProvider ?? LocationManager.shared
        self.store = store ?? ActivityStore.shared
        self.preferences = preferences ?? PreferencesStore.shared
        self.passedDays = passedDays ?? PassedDayStore.shared

        self.store.$activities
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] activities in
                // A deleted Activity's chevron state goes with it (spec 05).
                // Driven by store changes only — never on launch — so the
                // persisted set is not pruned against a not-yet-loaded store.
                self?.preferences.pruneCollapsedCards(keeping: Set(activities.map(\.id)))
                self?.scheduleReload()
            }
            .store(in: &cancellables)
        self.preferences.$homeLocation
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.scheduleReload()
                // The published value arrives before the property holds it,
                // so the status is re-read one hop later.
                Task { @MainActor [weak self] in self?.refreshLocationStatus() }
            }
            .store(in: &cancellables)
        self.locationProvider.locationPublisher
            .dropFirst()
            .compactMap { $0 }
            .sink { [weak self] fix in
                guard let self else { return }
                self.locationFailed = false
                self.locationRetryTask?.cancel()
                self.refreshLocationStatus(fix: fix)
                guard self.preferences.homeLocation == nil else { return }
                // Nothing is fetched without a live Activity, so the fix only
                // names the header. Reloading here would request again (no
                // fetched coordinate ever stops it) — a fix → request loop.
                guard self.hasLiveActivities else {
                    self.publishLocationWithoutFetch(fix: fix)
                    return
                }
                if let fetched = self.lastFetchedCoordinate,
                   !Self.isMeaningfulMove(from: fetched, to: fix.coordinate) { return }
                self.scheduleReload()
            }
            .store(in: &cancellables)
        self.locationProvider.authorizationPublisher
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] status in
                guard let self else { return }
                // A new status starts over: any earlier failure is moot.
                self.locationFailed = false
                self.locationRetryTask?.cancel()
                self.refreshLocationStatus(authorization: status)
                guard status == .authorizedWhenInUse || status == .authorizedAlways else {
                    // Denied/restricted are read from the provider, not a
                    // published property — tell the view to re-read them.
                    self.objectWillChange.send()
                    return
                }
                self.locationProvider.requestLocation()
            }
            .store(in: &cancellables)
        self.locationProvider.locationFailurePublisher
            .sink { [weak self] in
                self?.handleLocationFailure()
            }
            .store(in: &cancellables)

        publishHeaderName(for: resolveActiveLocation())
    }

    /// Bumps the generation before scheduling so an in-flight load can't
    /// publish stale state in the gap.
    private func scheduleReload() {
        loadGeneration += 1
        Task { await loadForecast() }
    }

    /// ~1 km — below this a fresh fix wouldn't change the hourly forecast.
    private static func isMeaningfulMove(from a: CLLocationCoordinate2D,
                                         to b: CLLocationCoordinate2D) -> Bool {
        abs(a.latitude - b.latitude) > 0.01 || abs(a.longitude - b.longitude) > 0.01
    }

    /// Built once per forecast (see `forecast`'s didSet) — the detail
    /// carousel reads it many times per step; profiled at ~64 µs per rebuild.
    private(set) var timeDeriver: TimeDeriver?

    /// False once the last Activity is deleted — the dashboard shows the
    /// empty state instead of POSTing an empty activities[] (ADR-0005
    /// requires non-empty).
    var hasActivities: Bool { !store.activities.isEmpty }

    /// Only live (non-dormant) Activities are ever sent in a request.
    var liveActivities: [AuthoredActivity] { store.activities.filter { !$0.isDormant } }

    /// False when nothing is live — no request is made.
    var hasLiveActivities: Bool { !liveActivities.isEmpty }

    /// The no-location state's grayed cards: one per authored Activity, in
    /// store order, carrying its name (note 13 — was a fixed two, nameless).
    var noLocationPlaceholders: [AuthoredActivity] { store.activities }

    /// True when "Enable location" should deep-link to system Settings
    /// instead of firing the permission prompt.
    var locationPermissionDenied: Bool {
        locationProvider.authorizationStatus == .denied
    }

    /// Restricted users can't toggle the permission, so the view shows honest
    /// copy instead of a dead-end CTA.
    var locationPermissionRestricted: Bool {
        locationProvider.authorizationStatus == .restricted
    }

    private var isAuthorized: Bool {
        locationProvider.authorizationStatus == .authorizedWhenInUse
            || locationProvider.authorizationStatus == .authorizedAlways
    }

    /// The "Enable location" CTA: fires the system prompt when not yet asked;
    /// warms a fresh fix when already authorized.
    func requestLocationAccess() {
        if isAuthorized {
            locationProvider.requestLocation()
        } else {
            locationProvider.requestAuthorization()
        }
    }

    /// First-launch onboarding (issue #16 — reverses audit F1 for the cold
    /// start): fire the system prompt immediately, so a new user defaults to
    /// where they actually are. The grant flows through the existing sinks
    /// (authorization change → fix request → reload).
    func requestInitialLocationPermissionIfNeeded() {
        guard preferences.homeLocation == nil,
              locationProvider.authorizationStatus == .notDetermined else { return }
        locationProvider.requestAuthorization()
    }

    /// True when the empty first screen (no Activity, nothing in the
    /// location chain) has no location on its way: permission was refused
    /// or is locked, or the last fix attempt errored. The prompt being up,
    /// or a granted fix still in flight, keeps it false — a user tapping
    /// Allow sees the name arrive, not a CTA blink.
    var showsLocationActionsOnEmptyScreen: Bool {
        guard !hasActivities, hasNoLocation else { return false }
        switch locationProvider.authorizationStatus {
        case .denied, .restricted:
            return true
        case .authorizedWhenInUse, .authorizedAlways:
            return locationFailed
        default:
            return false
        }
    }

    /// The return to the foreground: restores the one failed-fix retry,
    /// then reloads (which asks for a fresh fix while authorized).
    func returnToForeground() async {
        locationRetryAvailable = true
        await loadForecast()
    }

    /// A requested fix failed: flag it (the empty screen's way forward) and
    /// spend this foreground's one retry, if it is still there. A denial
    /// never retries — there is no fix to wait for.
    private func handleLocationFailure() {
        guard isAuthorized else { return }
        locationFailed = true
        refreshLocationStatus()
        guard locationRetryAvailable else { return }
        locationRetryAvailable = false
        let wait = locationRetryWait
        locationRetryTask = Task { [weak self] in
            await wait()
            guard !Task.isCancelled, let self, self.isAuthorized else { return }
            self.locationProvider.requestLocation()
        }
    }

    /// Resolves the active location and fetches ratings for the live
    /// Activities; publishes forecast/error/empty-state accordingly.
    func loadForecast() async {
        await loadForecast(showsLoading: true)
    }

    /// Re-draws the forecast for the store's current Activity list through
    /// the cache: a delete, reorder or dormancy drops/reorders the cached
    /// ratings with NO request; an add/edit POSTs only that Activity. The
    /// `store.$activities` sink already calls this on every store mutation,
    /// so callers (MANAGE's delete/reorder) just mutate `ActivityStore`;
    /// calling it directly as well is harmless.
    func reconcileForecastWithStore() async {
        await loadForecast()
    }

    /// Pull-to-refresh: always a full refetch — it bypasses a fresh cache
    /// (owner rule 2026-11-11) — but with a forecast already on screen
    /// `isLoading` stays false — the dashboard's full-screen spinner would
    /// unmount the card list, and with it the refresh control mid-pull.
    func refresh() async {
        await loadForecast(showsLoading: forecast == nil, bypassCache: true)
    }

    private func loadForecast(showsLoading: Bool, bypassCache: Bool = false) async {
        loadGeneration += 1
        let generation = loadGeneration

        // Every load warms a fix while authorized — with or without a live
        // Activity, so the header names the location on an empty store too
        // (#19: a launch with permission already granted fires no grant
        // change, and nothing else asks).
        if isAuthorized {
            locationProvider.requestLocation()
        }

        guard hasLiveActivities else {
            forecast = nil
            lastUpdated = nil
            errorMessage = nil
            isTransientError = false
            isLoading = false
            publishLocationWithoutFetch()
            return
        }

        // The full-screen spinner is for an empty screen only (owner,
        // 2026-11-12): a foreground reload that misses the cache — a GPS fix
        // across a 2-dp key — keeps the cards up while it refetches, the
        // posture a pull already had.
        isLoading = showsLoading && forecast == nil
        errorMessage = nil
        isTransientError = false

        guard let active = resolveActiveLocation() else {
            forecast = nil
            lastUpdated = nil
            hasNoLocation = true
            activeLocationName = nil
            refreshLocationStatus()
            isLoading = false
            return
        }
        hasNoLocation = false
        publishHeaderName(for: active)

        let coordinate = active.coordinate
        lastFetchedCoordinate = coordinate
        let activities = liveActivities.map(\.activityInput)
        let key = ForecastCache.key(lat: coordinate.latitude, lon: coordinate.longitude)
        let fingerprints = Self.fingerprints(activities)

        // A fresh entry is reconciled with the store instead of refetched
        // (owner rules 2026-11-11): unchanged Activities are replayed in the
        // store's order — a delete, reorder or dormancy is a local drop or
        // shuffle with no POST — and only added/edited Activities are POSTed.
        // Their ratings merge in only when the reply shares the entry's
        // `forecastStart` + `timezone` (one forecast, one set of indices);
        // otherwise the whole entry is replaced by the full refetch below.
        // Nothing is ever rated on the device (ADR-0002/0007).
        if !bypassCache, let entry = cache.entry(for: key), entry.isFresh(now: now()) {
            let cachedIds = Set(entry.response.activities.map(\.activityId))
            let changed = activities.filter {
                entry.fingerprints[$0.id] != fingerprints[$0.id] || !cachedIds.contains($0.id)
            }
            if changed.isEmpty {
                let replayed = entry.reconciled(order: activities.map(\.id), merging: [], fingerprints: fingerprints)
                if replayed.fingerprints != entry.fingerprints
                    || replayed.response.activities.map(\.activityId) != entry.response.activities.map(\.activityId) {
                    cache.store(replayed)
                }
                publish(replayed, for: active)
                return
            }
            isLoading = showsLoading && forecast == nil
            if !isWaitingOutRetryAfter,
               let reply = try? await api.fetchRatings(lat: coordinate.latitude,
                                                       lon: coordinate.longitude,
                                                       activities: changed) {
                guard generation == loadGeneration else { return }
                if reply.forecastStart == entry.response.forecastStart,
                   reply.timezone == entry.response.timezone {
                    let merged = entry.reconciled(order: activities.map(\.id), merging: reply.activities,
                                                  fingerprints: fingerprints)
                    cache.store(merged)
                    publish(merged, for: active)
                    return
                }
            }
            guard generation == loadGeneration else { return }
            // Fall through: a mismatched (or failed) single POST becomes the
            // full refetch, which replaces the entry wholesale.
        }

        // A stale (or bypassed) entry for this location is drawn at once and
        // stays up if the refetch fails — offline shows the last forecast
        // with its age (owner rule 4); the error state is for no cache at all.
        let fallback = cache.entry(for: key).map {
            $0.reconciled(order: activities.map(\.id), merging: [], fingerprints: fingerprints)
        }
        if let fallback, !fallback.response.activities.isEmpty {
            publish(fallback, for: active)
        }

        if isWaitingOutRetryAfter {
            showFailure(APIError.rateLimited(retryAfter: nil), fallback: fallback, for: active,
                        showsLoading: showsLoading)
            return
        }

        do {
            let result = try await api.fetchRatings(lat: coordinate.latitude,
                                                    lon: coordinate.longitude,
                                                    activities: activities)
            guard generation == loadGeneration else { return }
            let entry = ForecastCacheEntry(key: key, fetchedAt: now(), response: result,
                                           fingerprints: fingerprints)
            cache.store(entry)
            publish(entry, for: active)
            return
        } catch {
            guard generation == loadGeneration else { return }
            showFailure(error, fallback: fallback, for: active, showsLoading: showsLoading)
        }
    }

    private var isWaitingOutRetryAfter: Bool {
        guard let retryNotBefore else { return false }
        return now() < retryNotBefore
    }

    /// A failed full fetch. A transient failure (offline, 502, 429, 5xx) or
    /// a rejected request (400) with a cached forecast for this location
    /// keeps it on screen; a failed pull keeps the card list; otherwise the
    /// error state. A 429's `Retry-After` (capped) holds back the next POST.
    private func showFailure(_ error: Error, fallback: ForecastCacheEntry?,
                             for active: ActiveLocation, showsLoading: Bool) {
        guard let apiError = error as? APIError else {
            if keepsCacheOnFailure(fallback, for: active) { return }
            if keepsListOnFailure(showsLoading: showsLoading) { return }
            errorMessage = Self.unreachableMessage
            isTransientError = true
            isLoading = false
            return
        }
        if case .rateLimited(let retryAfter?) = apiError {
            retryNotBefore = now().addingTimeInterval(min(retryAfter, Self.retryAfterCap))
        }
        if apiError.isTransient || apiError.isRequestRejection,
           keepsCacheOnFailure(fallback, for: active) { return }
        if keepsListOnFailure(showsLoading: showsLoading) { return }
        errorMessage = apiError.userMessage
        isTransientError = apiError.isTransient
        isLoading = false
    }

    /// The fetch-less path's location state: the header name and the
    /// no-location signal, straight from the chain. `fix` is a fix being
    /// delivered: the real manager's `$location` publishes before the
    /// property holds it, so the provider can't be re-read for it yet.
    private func publishLocationWithoutFetch(fix: CLLocation? = nil) {
        let active = resolveActiveLocation(fix: fix)
        hasNoLocation = active == nil
        publishHeaderName(for: active)
    }

    /// The header's name for `active`. A hand-picked city keeps its name; the
    /// phone's own position shows the town found for it (known already, or
    /// from an earlier launch), else "Current location". A last-known
    /// position carries no name of its own, so it uses the saved town when
    /// that town belongs to the same rounded position.
    private func headerName(for active: ActiveLocation) -> String {
        switch active {
        case .gps(let coordinate):
            return townNames?.knownName(latitude: coordinate.latitude, longitude: coordinate.longitude)
                ?? active.displayName
        case .cached(let saved) where saved.name.isEmpty:
            return townNames?.knownName(latitude: saved.lat, longitude: saved.lon)
                ?? active.displayName
        case .home, .cached:
            return active.displayName
        }
    }

    /// Sets the header name for `active`, and when it is the phone's own
    /// position with no town known yet, asks for the town once and updates
    /// the header when the answer lands (a slow or failed lookup leaves
    /// "Current location" in place). Never touches a forecast request.
    private func publishHeaderName(for active: ActiveLocation?) {
        activeLocationName = active.map(headerName(for:))
        guard let townNames, case .gps(let coordinate)? = active,
              townNames.knownName(latitude: coordinate.latitude,
                                  longitude: coordinate.longitude) == nil else {
            refreshLocationStatus()
            return
        }
        townLookupsRunning += 1
        refreshLocationStatus()
        Task { [weak self] in
            let town = await townNames.townName(latitude: coordinate.latitude,
                                                longitude: coordinate.longitude)
            guard let self else { return }
            self.townLookupsRunning -= 1
            if town == nil { self.townLookupFailedCoordinate = coordinate }
            // The person may have picked a city or moved while this ran:
            // re-read the current location rather than assuming it.
            if town != nil {
                self.activeLocationName = self.resolveActiveLocation().map(self.headerName(for:))
            }
            self.refreshLocationStatus()
        }
    }

    /// Re-reads everything `locationStatus` holds. The three arguments carry
    /// a value that has just been published but that the provider or the
    /// settings do not hold yet (a publisher announces a change before it
    /// is stored); nil reads the current one.
    private func refreshLocationStatus(authorization newAuthorization: CLAuthorizationStatus? = nil,
                                       fix newFix: CLLocation? = nil) {
        let active = resolveActiveLocation(fix: newFix)
        let fixCoordinate = (newFix ?? locationProvider.location)?.coordinate
        // The town of the phone's own position, whether or not a picked city
        // is in use right now: clearing the city then shows it at once.
        let currentTownName: String?
        if let fixCoordinate {
            currentTownName = townNames?.knownName(latitude: fixCoordinate.latitude,
                                                   longitude: fixCoordinate.longitude)
        } else if case .cached(let saved)? = active, saved.name.isEmpty {
            currentTownName = townNames?.knownName(latitude: saved.lat, longitude: saved.lon)
        } else {
            currentTownName = nil
        }
        // Nothing will ever look a town up when there is no resolver; a
        // lookup for this very position that came back empty is over too.
        let townLookupHasEnded: Bool
        if townNames == nil {
            townLookupHasEnded = true
        } else if let fixCoordinate, let failed = townLookupFailedCoordinate {
            townLookupHasEnded = failed.latitude == fixCoordinate.latitude
                && failed.longitude == fixCoordinate.longitude
        } else {
            townLookupHasEnded = false
        }
        let isFinding = HomeLocationStatus.isFindingCurrentLocation(
            hasFix: fixCoordinate != nil,
            locationFailed: locationFailed,
            townIsKnown: currentTownName != nil,
            townLookupIsRunning: townLookupsRunning > 0,
            townLookupHasEnded: townLookupHasEnded)
        locationStatus.update(authorization: newAuthorization ?? locationProvider.authorizationStatus,
                              currentTownName: currentTownName,
                              isFindingCurrentLocation: isFinding)
    }

    /// Draws a cache entry: the forecast, its age, and the location side
    /// effects a successful fetch has always had.
    private func publish(_ entry: ForecastCacheEntry, for active: ActiveLocation) {
        forecast = entry.response.relabelled(from: store.activities)
        recordMorningResults()
        lastUpdated = entry.fetchedAt
        isLoading = false
        timezoneWarning = timezoneWarningIfNeeded(for: active, forecastTimezone: entry.response.timezone)
        if preferences.lastResolvedLocation != active.savedLocation {
            preferences.lastResolvedLocation = active.savedLocation
        }
    }

    /// A failure with a cached forecast for this location keeps it on
    /// screen, aged by its own fetch instant; no error state. The caller
    /// decides which failures qualify (`showFailure`).
    private func keepsCacheOnFailure(_ fallback: ForecastCacheEntry?, for active: ActiveLocation) -> Bool {
        guard let fallback, !fallback.response.activities.isEmpty else { return false }
        publish(fallback, for: active)
        return true
    }

    /// "Updated 10:43" — the drawn forecast's fetch instant on the device's
    /// clock (owner rule 4; the location zone is not needed). Nil with no
    /// forecast.
    var updatedLabel: String? {
        guard forecast != nil, let lastUpdated else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = deviceTimeZone
        formatter.dateFormat = "H:mm"
        return "Updated \(formatter.string(from: lastUpdated))"
    }

    private static func fingerprints(_ inputs: [ActivityInput]) -> [String: String] {
        Dictionary(inputs.map { ($0.id, ForecastCache.fingerprint($0)) }, uniquingKeysWith: { first, _ in first })
    }

    /// A failed pull over a live list keeps the cards on screen: no
    /// full-screen error replaces them (the `refresh()` promise). Clears
    /// `isLoading` and reports true so the caller returns without touching
    /// `errorMessage` / `isTransientError`. A first load (or a pull with no
    /// forecast yet) still surfaces the error.
    private func keepsListOnFailure(showsLoading: Bool) -> Bool {
        guard !showsLoading, forecast != nil else { return false }
        isLoading = false
        return true
    }

    /// Scores the detail carousel's span on the SERVER (owner rulings
    /// 2026-11-04): one `/rating` call to the last-fetched coordinate with
    /// the authored Activity re-sent with `window` = the span, reading the
    /// span day's bucket. Detail-only — never touches `forecast`, the load
    /// generation, or the error/loading state. Nil on any failure (no
    /// forecast or coordinate yet, an unsendable span, a thrown error, a
    /// reply past local midnight, or a missing bucket). No client formula.
    func scoreSpan(for authored: AuthoredActivity, span: Range<Int>) async -> SpanScore? {
        guard let deriver = timeDeriver,
              let coordinate = lastFetchedCoordinate,
              let window = SpanScoring.window(for: span, deriver: deriver),
              let bucket = SpanScoring.bucketIndex(for: span, deriver: deriver) else { return nil }
        let input = SpanScoring.request(from: authored.activityInput, window: window)
        do {
            let reply = try await api.fetchRatings(lat: coordinate.latitude,
                                                   lon: coordinate.longitude,
                                                   activities: [input])
            guard SpanScoring.replyDayZeroMatches(current: deriver, replyStart: reply.forecastStart) else {
                return nil
            }
            return SpanScoring.result(from: reply, bucketIndex: bucket, window: window)
        } catch {
            return nil
        }
    }

    /// The wizard's Review reveal (owner ruling 2026-11-11, item 5): the new
    /// Activity's card exactly as the dashboard will draw it — its real
    /// server score and colours. One `/rating` call to the last-fetched
    /// coordinate with the draft (no client score formula, ADR-0007); the
    /// strip and dots read the loaded forecast the same way the dashboard
    /// does. Nil when there is no forecast or coordinate yet, the draft has
    /// no Range, the reply rolled past local midnight, or the call fails —
    /// the reveal then keeps the empty-ring card.
    func reviewPreview(for authored: AuthoredActivity) async -> ReviewPreview? {
        guard let deriver = timeDeriver,
              let coordinate = lastFetchedCoordinate,
              authored.window != nil else { return nil }
        do {
            let reply = try await api.fetchRatings(lat: coordinate.latitude,
                                                   lon: coordinate.longitude,
                                                   activities: [authored.activityInput])
            guard SpanScoring.replyDayZeroMatches(current: deriver, replyStart: reply.forecastStart),
                  let rating = reply.activities.first else { return nil }
            let dayIndex = cardDayIndex(for: authored)
            return ReviewPreview(rating: rating,
                                 day: rawDay(for: rating, dayIndex: dayIndex),
                                 tiers: rangeStripTiers(for: authored, dayIndex: dayIndex),
                                 stripStartLocalHour: rangeSlots(for: authored, dayIndex: dayIndex).first?.localHour,
                                 weekDots: WeekDots.dots(for: rating, deriver: deriver,
                                                         nocturnal: authored.isNocturnal),
                                 verdictLine: VerdictLine(day: rawDay(for: rating, dayIndex: dayIndex),
                                                          deriver: deriver))
        } catch {
            return nil
        }
    }

    /// OK on the alert — remember the home so it never re-warns for it.
    func acknowledgeTimezoneWarning() {
        if let home = preferences.homeLocation {
            preferences.timezoneWarnedHome = home
        }
        timezoneWarning = nil
    }

    /// Home-only: GPS and cached locations track the user, so their clock is
    /// (or was) the device's own. An already-acknowledged home stays quiet.
    private func timezoneWarningIfNeeded(for active: ActiveLocation,
                                         forecastTimezone: String) -> String? {
        guard case .home(let home) = active,
              preferences.timezoneWarnedHome != home,
              let zone = TimeZone(identifier: forecastTimezone) else { return nil }
        return TimezoneMismatch.warning(homeName: home.name,
                                        forecastZone: zone,
                                        deviceZone: deviceTimeZone,
                                        at: Date())
    }

    /// The location chain: home → live GPS fix → last-resolved cache → nil
    /// (nil = show the no-location empty state, never a fallback coordinate).
    private func resolveActiveLocation(fix delivered: CLLocation? = nil) -> ActiveLocation? {
        if let home = preferences.homeLocation {
            return .home(home)
        }
        if let fix = delivered ?? locationProvider.location {
            return .gps(fix.coordinate)
        }
        if let cached = preferences.lastResolvedLocation {
            return .cached(cached)
        }
        return nil
    }

    // MARK: authored-activity lookups (icon + nocturnal labels)

    /// The authored source of a response activity, matched by the echoed id.
    func authoredActivity(forActivityId activityId: String) -> AuthoredActivity? {
        store.activities.first { $0.id == activityId }
    }

    /// Explicit icon from the authored model; nil lets the view fall back to
    /// the label heuristic.
    func iconSymbol(forActivityId activityId: String) -> String? {
        authoredActivity(forActivityId: activityId)?.iconSymbol
    }

    /// True when the authored window wraps midnight — the wire never echoes
    /// `window` (ADR-0004 amendment), so nocturnality reads the authored
    /// model; drives the "Tonight"/"… night" day labels.
    func isNocturnal(activityId: String) -> Bool {
        authoredActivity(forActivityId: activityId)?.isNocturnal ?? false
    }

    /// The day bucket the card shows: always 0 (today/tonight). The card is
    /// TODAY-ONLY (owner ruling 2026-10-02, spec 05) — the 2026-09-01
    /// passed-Range fall-forward is retired; the week is visible in the
    /// card's dot row instead.
    func cardDayIndex(for authored: AuthoredActivity) -> Int {
        0
    }

    /// The card's day at `dayIndex`.
    /// Nil when that day has no window — the card renders its none-state; the
    /// week lives in the dot row.
    func cardDay(for activity: ActivityRating, dayIndex: Int = 0) -> Day? {
        guard activity.days.indices.contains(dayIndex) else { return nil }
        let day = activity.days[dayIndex]
        return day.rating != nil ? day : nil
    }

    /// The RAW day bucket at `dayIndex` — unlike `cardDay(for:)` this does
    /// NOT drop a rating-null day. ADR-0011's `score` is computed
    /// independently of the verdict, so a null day still carries a real (low)
    /// score and the v2 ring must draw it (the frame's red 31). Read the
    /// score through here; read the window through `cardDay`.
    func rawDay(for activity: ActivityRating, dayIndex: Int = 0) -> Day? {
        guard activity.days.indices.contains(dayIndex) else { return nil }
        return activity.days[dayIndex]
    }

    // MARK: Passed day (lane RETHINK, owner ruling 05 a)

    /// True once today's chosen hours are over for this Activity — the card
    /// then shows tomorrow and the detail opens on it.
    func hasPassedToday(activityId: String) -> Bool {
        guard let authored = authoredActivity(forActivityId: activityId),
              let rating = rating(forActivityId: activityId) else { return false }
        return PassedDay.hasPassed(window: authored.window, days: rating.days,
                                   deriver: timeDeriver, now: now())
    }

    /// The day the card shows, its ring caption and its greyed dot.
    func shownCardDay(forActivityId activityId: String) -> PassedDay.CardDay {
        PassedDay.CardDay(passed: hasPassedToday(activityId: activityId))
    }

    /// Day 0's bucket date in the location's zone — the passed-day key.
    var todayKey: String? { timeDeriver?.dateKey(forDayIndex: 0) }

    func passedDayEntry(activityId: String) -> PassedDayStore.Entry {
        todayKey.map { passedDays.entry(activityId: activityId, date: $0) } ?? .init()
    }

    func dismissPassedOverlay(activityId: String) {
        guard let todayKey else { return }
        objectWillChange.send()
        passedDays.dismissOverlay(activityId: activityId, date: todayKey)
    }

    func dismissHoursOverRow(activityId: String) {
        guard let todayKey else { return }
        objectWillChange.send()
        passedDays.dismissRow(activityId: activityId, date: todayKey)
    }

    /// Retains every rated day 0 seen before its hours are over — the
    /// hours-over row's "Best was …" (owner ruling 06 a). Last seen wins;
    /// a null or passed day 0 writes nothing.
    func recordMorningResults() {
        guard let forecast, let deriver = timeDeriver, let todayKey else { return }
        for rating in forecast.activities where !hasPassedToday(activityId: rating.activityId) {
            guard let day = rating.days.first(where: { $0.dayIndex == 0 }),
                  let result = MorningResult(VerdictLine(day: day, deriver: deriver)) else { continue }
            passedDays.recordMorning(result, activityId: rating.activityId, date: todayKey)
        }
    }

    /// The current response's rating for an authored id — keeps a pushed
    /// detail view live across a refetch.
    func rating(forActivityId activityId: String) -> ActivityRating? {
        forecast?.activities.first { $0.activityId == activityId }
    }

    /// Every forecast hour the detail v3 stepper may walk in a day bucket:
    /// the bucket's own local-day span, widened to cover its Range hours (a
    /// nocturnal Range runs past midnight). Its lower bound is where `−`
    /// dims (owner ruling 2026-09-30 — the walkable edge, not the Range
    /// start). Nil without a forecast.
    func walkableHourRange(for authored: AuthoredActivity, dayIndex: Int = 0) -> Range<Int>? {
        guard let deriver = timeDeriver,
              let hourCount = forecast?.hours.count, hourCount > 0 else { return nil }
        // The FULL Range (gone hours included — owner ruling 2026-11-04), so
        // the row can show the hours of the Range before the forecast start.
        let rangeHours = rangeSlotPositions(for: authored, dayIndex: dayIndex)
        guard let daySpan = deriver.hourRange(forDayIndex: dayIndex, hourCount: hourCount) else {
            return rangeHours
        }
        guard let rangeHours, !rangeHours.isEmpty else {
            return daySpan.isEmpty ? nil : daySpan
        }
        let span = Swift.min(daySpan.lowerBound, rangeHours.lowerBound)
            ..< Swift.max(daySpan.upperBound, rangeHours.upperBound)
        return span.isEmpty ? nil : span
    }

    /// The forecast location's local hour at a global `hours[]` index — the
    /// strip's boundary numerals and the stepper's clock label read it.
    func localHour(at index: Int) -> Int? { timeDeriver?.localHour(at: index) }

    // MARK: Range hours — the client twin of the server's window filter

    /// The global hours[] indices the Activity's Range covers within a day
    /// bucket (a wrapped Range stitches the evening with the next morning —
    /// the morning tail belongs to its evening, ADR-0004 amendment).
    /// Nil when dormant, without a forecast, or when no in-range hour exists.
    func rangeHourIndices(for authored: AuthoredActivity, dayIndex: Int) -> Range<Int>? {
        authored.window.flatMap { rangeHourIndices(window: $0, dayIndex: dayIndex) }
    }

    /// True when a same-day Range has no forecast hour left today — the
    /// forecast starts at the current hour, so an empty day-0 slice means the
    /// Range has fully passed. Drives the editor's "already passed" save
    /// alert (the card no longer falls forward — it is
    /// today-only since 2026-10-02). A wrapped Range never "passes"
    /// (tonight is always ahead of, or inside, the forecast).
    func rangeHasPassedToday(_ window: WindowSpec) -> Bool {
        guard !window.isWrapped, forecast != nil else { return false }
        return rangeHourIndices(window: window, dayIndex: 0) == nil
    }

    /// The window-only core of the Range filter — the draft editor has a
    /// WindowSpec before an AuthoredActivity exists.
    func rangeHourIndices(window: WindowSpec, dayIndex: Int) -> Range<Int>? {
        guard let deriver = timeDeriver,
              let hourCount = forecast?.hours.count, hourCount > 0 else {
            return nil
        }
        var lower: Int?
        var upper: Int?
        for index in 0..<hourCount {
            let day = deriver.dayOrdinal(at: index)
            if day > dayIndex + 1 { break }
            let hour = deriver.localHour(at: index)
            let inRange: Bool
            if window.isWrapped {
                inRange = (day == dayIndex && hour >= window.startHour)
                    || (day == dayIndex + 1 && hour < window.endHour)
            } else {
                inRange = day == dayIndex && hour >= window.startHour && hour < window.endHour
            }
            if inRange {
                if lower == nil { lower = index }
                upper = index + 1
            }
        }
        guard let lower, let upper else { return nil }
        return lower..<upper
    }

    // MARK: Range slots — the full authored Range, gone hours included

    /// The full authored Range of a day bucket as global positions — hours
    /// before `hours[0]` are negative (owner ruling 2026-11-04: both the card
    /// strip and the detail row always draw the whole Range). Nil when
    /// dormant or without a forecast.
    func rangeSlotPositions(for authored: AuthoredActivity, dayIndex: Int) -> Range<Int>? {
        guard let window = authored.window, let deriver = timeDeriver, forecast != nil else { return nil }
        return deriver.rangePositions(window: window, dayIndex: dayIndex)
    }

    /// The day-local slots for global positions; `index` nil where there is
    /// no forecast data.
    func slots(in positions: Range<Int>) -> [HourSlot] {
        guard let deriver = timeDeriver, let hourCount = forecast?.hours.count else { return [] }
        return positions.map { deriver.slot(at: $0, hourCount: hourCount) }
    }

    /// The full Range's slots in a day bucket; empty when dormant/no forecast.
    func rangeSlots(for authored: AuthoredActivity, dayIndex: Int) -> [HourSlot] {
        rangeSlotPositions(for: authored, dayIndex: dayIndex).map(slots(in:)) ?? []
    }

    /// The card strip's segments over the full Range: a tier per hour with
    /// data still ahead (or under way), nil for a passed hour or one with no
    /// data — drawn as the grey track, never tier-coloured.
    func rangeStripTiers(for authored: AuthoredActivity, dayIndex: Int, now: Date? = nil) -> [HourTier?] {
        guard let deriver = timeDeriver, let hours = forecast?.hours else { return [] }
        let now = now ?? self.now()
        return rangeSlots(for: authored, dayIndex: dayIndex).map { slot in
            guard let index = slot.index, !deriver.hasPassed(slot.position, now: now) else { return nil }
            return HourQuality.tier(for: hours[index], thresholds: authored.thresholds)
        }
    }

    /// The forecast hours the Range covers in a day bucket; empty when none.
    func rangeHours(for authored: AuthoredActivity, dayIndex: Int) -> [HourlyWeather] {
        guard let range = rangeHourIndices(for: authored, dayIndex: dayIndex),
              let hours = forecast?.hours else {
            return []
        }
        return Array(hours[range])
    }

    /// Per-hour quality tiers over the Range hours — feeds the v2 card's
    /// hour strip. Empty when none.
    func rangeTiers(for authored: AuthoredActivity, dayIndex: Int) -> [HourTier] {
        rangeHours(for: authored, dayIndex: dayIndex)
            .map { HourQuality.tier(for: $0, thresholds: authored.thresholds) }
    }

    /// The hour at the day's window start — chips read their values here.
    /// startIndex is a global index into hours[].
    func windowStartHour(for day: Day) -> HourlyWeather? {
        guard let startIndex = day.startIndex,
              let hours = forecast?.hours,
              hours.indices.contains(startIndex) else {
            return nil
        }
        return hours[startIndex]
    }

    /// The half-open hours[startIndex..<endIndex] slice for a day's Window;
    /// empty when indices are absent or out of range.
    func windowHours(for day: Day) -> [HourlyWeather] {
        guard let startIndex = day.startIndex,
              let endIndex = day.endIndex,
              let hours = forecast?.hours,
              startIndex >= 0, startIndex < endIndex, endIndex <= hours.count else {
            return []
        }
        return Array(hours[startIndex..<endIndex])
    }
}
