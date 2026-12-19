import Foundation

/// The single source of truth for the user's authored Activity list.
/// Ordered (store order = request order = card order), EMPTY on first launch
/// (the Add Activity controls are the only path in — the template showcase was
/// removed 2026-09-01), persisted to UserDefaults on every mutation.
@MainActor
final class ActivityStore: ObservableObject {
    static let shared = ActivityStore(purgesForBuild10: true)

    static let storageKey = "authoredActivities"

    /// Where a stored list that no longer decodes is kept, byte for byte, so
    /// a failed decode never destroys the user's Activities.
    static let recoveryKey = "authoredActivities.undecodable"

    /// The build-10 purge's stored marker (owner ruling 2026-11-11): set once
    /// the purge has run, on every load path, so it runs exactly once per
    /// install. A fixed key — never the bundle version, which App Store
    /// Connect may assign differently.
    static let build10PurgeKey = "activityPurge.build10"

    /// Readings the app no longer offers, removed from stored Activities on
    /// the first launch that carries the step. Dust Alert: the reading is not
    /// available from the forecast data, so it is not offered.
    static let retiredMetricKeys: Set<String> = ["dustAlert"]

    /// The retired-reading step's stored marker: set once the step has run,
    /// so it runs exactly once per install. A fixed key, like the build-10
    /// marker.
    static let retiredMetricStripKey = "metricRetirement.dustAlert"

    /// Soft quantity cap — must stay well under the server's ~50 hard
    /// ceiling (ADR-0005).
    /// A plain constant, readable off the main actor (the copy that names it
    /// is not tied to the main actor).
    nonisolated static let softCap = 10

    /// Every id the retired seed catalog ever shipped (incl. "stargazing",
    /// dropped from the catalog before the catalog itself was removed) — the
    /// launch-purge target set. A DORMANT row with one of these ids is
    /// showcase residue on an existing install, not user data.
    static let legacySeedIds: Set<String> = ["cycling", "fishing-lite", "running", "stargazing"]

    @Published private(set) var activities: [AuthoredActivity] = []

    /// True when THIS load ran the build-10 purge over a stored list — the
    /// push registration reads it to send one empty snapshot (the server
    /// goes dormant; the device row is never deleted, ADR-0010).
    private(set) var purgedOnLoad = false

    /// True when THIS load removed a retired reading from a stored Activity
    /// — the push registration reads it to send the changed list once.
    private(set) var strippedRetiredMetricsOnLoad = false

    /// True while the list on screen is a stand-in for a stored list that
    /// failed to decode — the push registration then sends no snapshot, so
    /// a decode failure never empties the server copy. The next saved edit
    /// clears it.
    private(set) var loadFailed = false

    private let defaults: UserDefaults
    /// First-load contents when nothing is persisted. Production passes
    /// nothing (empty first launch) — this is a test/preview seam only.
    private let seeds: [AuthoredActivity]

    /// `purgesForBuild10` is the production switch (the shared store only):
    /// test stores default to off so a pre-persisted list loads as written.
    init(defaults: UserDefaults = .standard,
         seeds: [AuthoredActivity] = [],
         purgesForBuild10: Bool = false) {
        self.defaults = defaults
        self.seeds = seeds
        if purgesForBuild10 { runBuild10PurgeIfNeeded() }
        // On every store, not behind a switch: it changes nothing on a list
        // without a retired reading.
        stripRetiredMetricsIfNeeded()
        load()
    }

    /// The build-10 purge (owner ruling 2026-11-11 — every install starts
    /// empty on this build): on the first launch that carries the marker
    /// check, every stored Activity and the per-card state keyed on them
    /// (the collapsed-card ids) are deleted. A fresh install has nothing to
    /// purge and is only stamped. A UI-test mock run is stamped without
    /// purging — its seeded store is the harness's starting state.
    private func runBuild10PurgeIfNeeded() {
        guard !defaults.bool(forKey: Self.build10PurgeKey) else { return }
        defaults.set(true, forKey: Self.build10PurgeKey)
        #if DEBUG
        if ProcessInfo.processInfo.isUITestMockRun { return }
        #endif
        guard let data = defaults.data(forKey: Self.storageKey) else { return }
        let hadActivities = (try? JSONDecoder().decode([AuthoredActivity].self, from: data))
            .map { !$0.isEmpty } ?? true
        defaults.set(try? JSONEncoder().encode([AuthoredActivity]()), forKey: Self.storageKey)
        defaults.removeObject(forKey: PreferencesStore.collapsedCardsKey)
        purgedOnLoad = hadActivities
    }

    /// The retired-reading step: on the first launch that carries it, every
    /// stored Activity loses the retired readings from both its shown
    /// readings and its limits; nothing else changes. A list without one is
    /// left byte for byte, and a list that does not decode is left for
    /// `load()` to keep as the recovery copy. The marker is set either way.
    private func stripRetiredMetricsIfNeeded() {
        guard !defaults.bool(forKey: Self.retiredMetricStripKey) else { return }
        defaults.set(true, forKey: Self.retiredMetricStripKey)
        guard let data = defaults.data(forKey: Self.storageKey),
              let stored = try? JSONDecoder().decode([AuthoredActivity].self, from: data) else { return }
        let stripped = stored.map(Self.strippingRetiredMetrics)
        guard stripped != stored, let strippedData = try? JSONEncoder().encode(stripped) else { return }
        defaults.set(strippedData, forKey: Self.storageKey)
        strippedRetiredMetricsOnLoad = true
    }

    /// `activity` without the retired readings. One left with no reading,
    /// or with readings but no limit, is parked (its Range cleared): a
    /// request with no readings would be refused, and one with no limit
    /// would rate every hour Perfect and push alerts from nothing. It is
    /// kept, shown parked, and never sent until the user edits it and
    /// confirms a Range again.
    static func strippingRetiredMetrics(_ activity: AuthoredActivity) -> AuthoredActivity {
        let hadRetiredReading = activity.displayMetrics.contains { retiredMetricKeys.contains($0) }
            || activity.thresholds.keys.contains { retiredMetricKeys.contains($0) }
        guard hadRetiredReading else { return activity }
        var stripped = activity
        stripped.displayMetrics = activity.displayMetrics.filter { !retiredMetricKeys.contains($0) }
        stripped.thresholds = activity.thresholds.filter { !retiredMetricKeys.contains($0.key) }
        if stripped.displayMetrics.isEmpty || stripped.thresholds.isEmpty {
            stripped.window = nil
        }
        return stripped
    }

    var isAtCap: Bool { activities.count >= Self.softCap }

    // MARK: mutations — every one persists synchronously

    /// Appends and persists. Returns false (storing nothing) at the soft cap —
    /// callers must not assume success.
    @discardableResult
    func add(_ activity: AuthoredActivity) -> Bool {
        guard !isAtCap else { return false }
        activities.append(activity)
        persist()
        return true
    }

    func update(_ activity: AuthoredActivity) {
        guard let index = activities.firstIndex(where: { $0.id == activity.id }) else { return }
        activities[index] = activity
        persist()
    }

    /// Renames one Activity (the Activity page's Name circle). Refuses, and
    /// stores nothing, for an unknown id or a name that is empty once
    /// trimmed. The saved name follows the editor's rule (trimmed, first
    /// letter capitalised). Goes through `update`, so it persists and
    /// publishes like any edit — and the push registration re-sends the
    /// device snapshot off that same publish, so notifications use the new
    /// name. Returns whether a rename was stored.
    @discardableResult
    func rename(id: String, to rawName: String) -> Bool {
        guard ActivityRename.canSave(rawName: rawName),
              var activity = activities.first(where: { $0.id == id }) else { return false }
        activity.label = ActivityRename.savedName(rawName: rawName)
        update(activity)
        return true
    }

    /// Deleting the last Activity lands the true-empty Add-CTA state — there
    /// is no showcase to re-seed. A no-op delete (unknown id) never persists.
    func delete(id: String) {
        let countBefore = activities.count
        activities.removeAll { $0.id == id }
        guard activities.count != countBefore else { return }
        persist()
    }

    /// True when `move(id:by:)` would land inside the list — the card
    /// menu's Move Up / Move Down enable on it.
    func canMove(id: String, by offset: Int) -> Bool {
        guard let index = activities.firstIndex(where: { $0.id == id }) else { return false }
        return offset != 0 && activities.indices.contains(index + offset)
    }

    /// Reorders one Activity by `offset` places (−1 = up) and persists —
    /// store order is card order and request order. Past either end, or an
    /// unknown id, is a no-op that never persists. The dashboard reloads
    /// through the forecast cache with no POST (lane CACHE's rule).
    func move(id: String, by offset: Int) {
        guard canMove(id: id, by: offset),
              let index = activities.firstIndex(where: { $0.id == id }) else { return }
        let activity = activities.remove(at: index)
        activities.insert(activity, at: index + offset)
        persist()
    }

    /// "Delete my data" (owner ruling 29): every Activity, dormant ones
    /// included, and the kept copy of an undecodable list — removed from
    /// storage, not just emptied. Called only after the server confirmed
    /// its erase. The build-10 marker stays (it is an app marker, not user
    /// data), so the next launch loads an empty list.
    func eraseAll() {
        activities = []
        defaults.removeObject(forKey: Self.storageKey)
        defaults.removeObject(forKey: Self.recoveryKey)
        loadFailed = false
        purgedOnLoad = false
    }

    // MARK: persistence

    /// First launch (no stored data) lands on the seam's `seeds` — empty in
    /// production. A persisted EMPTY list is a user choice, not a first
    /// launch — never re-seed it. A stored list that no longer decodes is
    /// never overwritten: it is copied, byte for byte, to `recoveryKey`, the
    /// store shows `seeds` in memory only, and `loadFailed` holds the push
    /// snapshot back until the user's own next edit is saved.
    private func load() {
        guard let data = defaults.data(forKey: Self.storageKey) else {
            activities = seeds
            persist()
            return
        }
        do {
            let decoded = try JSONDecoder().decode([AuthoredActivity].self, from: data)
            activities = Self.purgingLegacySeeds(decoded)
            if activities.count != decoded.count { persist() }
        } catch {
            defaults.set(data, forKey: Self.recoveryKey)
            loadFailed = true
            activities = seeds
        }
    }

    /// The 2026-09-01 template-removal cleanup: a DORMANT activity descending
    /// from the retired seed catalog (a never-confirmed showcase card) is
    /// dropped; anything the user confirmed (windowed) or authored from
    /// scratch survives, whatever its origin. Idempotent — safe on every load.
    /// A showcase card always carried readings and limits, so a dormant one
    /// with no reading or no limit is the user's own, parked by the
    /// retired-reading step — never dropped.
    static func purgingLegacySeeds(_ list: [AuthoredActivity]) -> [AuthoredActivity] {
        list.filter { activity in
            let seedDescended = activity.templateOrigin != nil || legacySeedIds.contains(activity.id)
            let parkedByRetiredReadingStep = activity.displayMetrics.isEmpty || activity.thresholds.isEmpty
            return !(activity.isDormant && seedDescended && !parkedByRetiredReadingStep)
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(activities) else { return }
        defaults.set(data, forKey: Self.storageKey)
        loadFailed = false
    }
}
