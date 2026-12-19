import XCTest
@testable import TimeIt

/// ActivityStore: EMPTY on first launch (templates removed 2026-09-01),
/// persisted to UserDefaults on every mutation, and the one-time launch purge
/// that drops dormant showcase residue from pre-removal installs.
@MainActor
final class ActivityStoreTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "ActivityStoreTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makeStore(seeds: [AuthoredActivity] = []) -> ActivityStore {
        ActivityStore(defaults: defaults, seeds: seeds)
    }

    private func makeActivity(id: String = UUID().uuidString,
                              label: String = "Padel",
                              templateOrigin: String? = nil,
                              window: WindowSpec? = WindowSpec(startHour: 16, endHour: 19)) -> AuthoredActivity {
        AuthoredActivity(id: id,
                         label: label,
                         iconSymbol: "questionmark.circle",
                         templateOrigin: templateOrigin,
                         displayMetrics: ["temp"],
                         thresholds: ["temp": Threshold(min: 15, max: 35, required: true)],
                         window: window)
    }

    /// Persists a list directly, bypassing the store — the shape of a
    /// pre-existing install's UserDefaults.
    private func persistDirectly(_ activities: [AuthoredActivity]) {
        defaults.set(try! JSONEncoder().encode(activities), forKey: ActivityStore.storageKey)
    }

    // MARK: first launch

    func testFirstLaunchIsEmptyAndPersists() {
        let store = makeStore()

        XCTAssertTrue(store.activities.isEmpty, "no templates — first launch is the Add-CTA state")
        XCTAssertNotNil(defaults.data(forKey: ActivityStore.storageKey),
                        "the empty list persists immediately so it is stable across launches")
    }

    // MARK: rename

    func testRenameStoresTheTrimmedCapitalisedNameAndPersistsIt() {
        let store = makeStore(seeds: [makeActivity(id: "padel", label: "Padel")])

        let renamed = store.rename(id: "padel", to: "  evening padel \n")

        XCTAssertTrue(renamed)
        XCTAssertEqual(store.activities.first?.label, "Evening padel")
        let reloaded = makeStore()
        XCTAssertEqual(reloaded.activities.first?.label, "Evening padel", "the stored record has the new name")
        XCTAssertEqual(reloaded.activities.first?.thresholds, store.activities.first?.thresholds,
                       "only the name changes")
    }

    func testRenameToAnEmptyOrBlankNameIsRefusedAndStoresNothing() {
        let store = makeStore(seeds: [makeActivity(id: "padel", label: "Padel")])

        XCTAssertFalse(store.rename(id: "padel", to: ""))
        XCTAssertFalse(store.rename(id: "padel", to: "   \n "))

        XCTAssertEqual(store.activities.first?.label, "Padel")
    }

    func testRenameOfAnUnknownIdChangesNothing() {
        let store = makeStore(seeds: [makeActivity(id: "padel", label: "Padel")])

        XCTAssertFalse(store.rename(id: "missing", to: "Tennis"))

        XCTAssertEqual(store.activities.map(\.label), ["Padel"])
    }

    // MARK: mutations + persistence round-trip

    func testAddAppendsAndRoundTripsThroughUserDefaults() {
        let store = makeStore()
        let padel = makeActivity(label: "Padel")

        store.add(padel)

        XCTAssertEqual(store.activities.last?.label, "Padel")
        let fresh = makeStore()
        XCTAssertEqual(fresh.activities.map(\.id), store.activities.map(\.id))
        XCTAssertEqual(fresh.activities.last?.label, "Padel")
    }

    func testUpdateReplacesByIdWithoutChangingOrderOrId() {
        let store = makeStore()
        let first = makeActivity(label: "Padel")
        let second = makeActivity(label: "Tennis")
        store.add(first)
        store.add(second)
        var edited = first
        edited.label = "Beach Padel"

        store.update(edited)

        XCTAssertEqual(store.activities.map(\.id), [first.id, second.id], "order and id unchanged")
        XCTAssertEqual(store.activities[0].label, "Beach Padel")
        XCTAssertEqual(makeStore().activities[0].label, "Beach Padel")
    }

    func testDeleteRemovesByIdAndLastDeleteLandsTrueEmpty() {
        let store = makeStore()
        let padel = makeActivity(label: "Padel")
        store.add(padel)

        store.delete(id: padel.id)

        XCTAssertTrue(store.activities.isEmpty,
                      "deleting the last Activity lands the Add-CTA state — nothing re-seeds")
        XCTAssertTrue(makeStore().activities.isEmpty,
                      "a persisted empty list is a user choice, not a first launch — never re-seeded")
    }

    func testNoOpDeleteDoesNotPersist() {
        let store = makeStore(seeds: [makeActivity(label: "Padel")])
        // A marker in storage that any write by the store would overwrite.
        let untouchedStorageSentinel = Data("sentinel".utf8)
        defaults.set(untouchedStorageSentinel, forKey: ActivityStore.storageKey)

        store.delete(id: "ghost")

        XCTAssertEqual(store.activities.count, 1, "nothing was removed")
        XCTAssertEqual(defaults.data(forKey: ActivityStore.storageKey), untouchedStorageSentinel,
                       "a delete that removes nothing writes nothing")
    }

    // MARK: launch purge — template-removal cleanup of existing installs

    func testLaunchPurgeDropsDormantLegacySeedsIncludingRetiredIds() {
        let dormantSeeds = ["cycling", "fishing-lite", "running", "stargazing"].map {
            makeActivity(id: $0, label: $0, window: nil)
        }
        let survivor = makeActivity(label: "Padel")
        persistDirectly(dormantSeeds + [survivor])

        let store = makeStore()

        XCTAssertEqual(store.activities.map(\.id), [survivor.id],
                       "dormant showcase residue is purged — incl. stargazing, retired before the catalog itself")
        XCTAssertEqual(makeStore().activities.map(\.id), [survivor.id], "the purge persists")
    }

    func testLaunchPurgeKeepsConfirmedActivitiesWhateverTheirOrigin() {
        let confirmedSeed = makeActivity(id: "cycling", label: "Cycling",
                                         window: WindowSpec(startHour: 6, endHour: 10))
        let confirmedCopy = makeActivity(label: "Morning Ride", templateOrigin: "cycling",
                                         window: WindowSpec(startHour: 6, endHour: 10))
        persistDirectly([confirmedSeed, confirmedCopy])

        let store = makeStore()

        XCTAssertEqual(store.activities.map(\.id), [confirmedSeed.id, confirmedCopy.id],
                       "a confirmed (windowed) activity is the user's, whatever its origin")
    }

    func testLaunchPurgeDropsDormantTemplateCopiesButKeepsDormantScratchWork() {
        let dormantCopy = makeActivity(label: "Ride", templateOrigin: "cycling", window: nil)
        let dormantScratch = makeActivity(label: "Padel", window: nil)
        persistDirectly([dormantCopy, dormantScratch])

        let store = makeStore()

        XCTAssertEqual(store.activities.map(\.id), [dormantScratch.id],
                       "seed-descended dormancy is residue; scratch dormancy is the user's own work")
    }

    // MARK: robustness

    func testCorruptPersistedDataFallsBackToEmpty() {
        defaults.set(Data("not json".utf8), forKey: ActivityStore.storageKey)

        let store = makeStore()

        XCTAssertTrue(store.activities.isEmpty, "corrupt data must fall back to empty, not crash")
        XCTAssertTrue(makeStore().activities.isEmpty)
    }

    func testACorruptStoredListLeavesStorageByteIdentical() {
        let raw = Data(#"[{"id":"padel","label":"Padel","newField":"#.utf8)
        defaults.set(raw, forKey: ActivityStore.storageKey)

        let store = makeStore()
        _ = makeStore()  // a second launch must not overwrite it either

        XCTAssertTrue(store.activities.isEmpty)
        XCTAssertEqual(defaults.data(forKey: ActivityStore.storageKey), raw,
                       "a failed decode never overwrites the stored list")
        XCTAssertEqual(defaults.data(forKey: ActivityStore.recoveryKey), raw,
                       "the raw value is kept under the recovery key")
    }

    func testAnAddAfterAFailedDecodeSavesTheNewListAndKeepsTheRecoveryCopy() {
        let raw = Data("not json".utf8)
        defaults.set(raw, forKey: ActivityStore.storageKey)
        let store = makeStore()

        store.add(makeActivity(id: "padel"))

        XCTAssertEqual(makeStore().activities.map(\.id), ["padel"], "the user's new list persists")
        XCTAssertEqual(defaults.data(forKey: ActivityStore.recoveryKey), raw)
    }

    // MARK: soft quantity cap

    /// Owner ruling 21: the at-cap copy reads "You can have up to 10
    /// Activities." through this constant, so the number is pinned here.
    func testSoftCapIsTen() {
        XCTAssertEqual(ActivityStore.softCap, 10)
    }

    func testAddIsRefusedAtTheSoftCap() {
        let store = makeStore()
        while store.activities.count < ActivityStore.softCap {
            XCTAssertTrue(store.add(makeActivity()), "adds under the cap must report success")
        }

        XCTAssertTrue(store.isAtCap)
        XCTAssertFalse(store.add(makeActivity(label: "One Too Many")),
                       "a refused add must report failure so the UI can react — the Add sheet is open when the cap races in via another scene")
        XCTAssertEqual(store.activities.count, ActivityStore.softCap, "the soft cap is enforced")
        XCTAssertLessThan(ActivityStore.softCap, 50, "soft cap must stay under the ADR-0005 hard ceiling")
    }

    // MARK: build-10 purge (owner ruling 2026-11-11 — every install starts empty)

    private func makePurgingStore() -> ActivityStore {
        ActivityStore(defaults: defaults, purgesForBuild10: true)
    }

    func testBuild10PurgeEmptiesASeededStoreAndItsPerCardState() {
        persistDirectly([makeActivity(id: "a", label: "Padel"), makeActivity(id: "b", label: "Tennis")])
        defaults.set(try! JSONEncoder().encode(["a"]), forKey: PreferencesStore.collapsedCardsKey)

        let store = makePurgingStore()

        XCTAssertTrue(store.activities.isEmpty, "every stored Activity is deleted, confirmed ones too")
        XCTAssertTrue(store.purgedOnLoad)
        XCTAssertNil(defaults.data(forKey: PreferencesStore.collapsedCardsKey),
                     "per-card state keyed on the deleted ids goes with them")
        XCTAssertTrue(ActivityStore(defaults: defaults).activities.isEmpty, "the purge persisted")
    }

    func testBuild10PurgeRunsOnceOnly() {
        persistDirectly([makeActivity(id: "a")])
        _ = makePurgingStore()
        let store = makeStore()
        store.add(makeActivity(id: "fresh", label: "Fresh"))

        let second = makePurgingStore()

        XCTAssertEqual(second.activities.map(\.id), ["fresh"], "a second launch does nothing")
        XCTAssertFalse(second.purgedOnLoad)
    }

    func testBuild10PurgeStampsAFreshInstallSoItsNewActivitiesSurvive() {
        let first = makePurgingStore()
        XCTAssertFalse(first.purgedOnLoad, "nothing stored — nothing to purge")
        first.add(makeActivity(id: "new"))

        XCTAssertEqual(makePurgingStore().activities.map(\.id), ["new"],
                       "the fresh install was stamped, so the next launch keeps its Activity")
    }

    func testAStoredEmptyListIsStampedWithoutCountingAsAPurge() {
        persistDirectly([])

        XCTAssertFalse(makePurgingStore().purgedOnLoad, "no Activities were deleted — no empty PUT owed")
    }

    func testTestStoresNeverPurgeByDefault() {
        persistDirectly([makeActivity(id: "a")])

        XCTAssertEqual(makeStore().activities.map(\.id), ["a"])
    }

    // MARK: reorder (the card menu's Move — build 10)

    func testMoveReordersAndPersists() {
        let store = makeStore()
        ["a", "b", "c"].forEach { store.add(makeActivity(id: $0)) }

        store.move(id: "c", by: -1)
        XCTAssertEqual(store.activities.map(\.id), ["a", "c", "b"])
        store.move(id: "a", by: 1)
        XCTAssertEqual(store.activities.map(\.id), ["c", "a", "b"])

        XCTAssertEqual(makeStore().activities.map(\.id), ["c", "a", "b"], "the order persists")
    }

    func testMoveIsANoOpPastEitherEndOrForAnUnknownId() {
        let store = makeStore()
        ["a", "b"].forEach { store.add(makeActivity(id: $0)) }

        XCTAssertFalse(store.canMove(id: "a", by: -1), "the first card cannot move up")
        XCTAssertFalse(store.canMove(id: "b", by: 1), "the last card cannot move down")
        XCTAssertFalse(store.canMove(id: "zzz", by: 1))
        XCTAssertTrue(store.canMove(id: "a", by: 1))

        // A marker in storage that any write by the store would overwrite.
        let untouchedStorageSentinel = Data("sentinel".utf8)
        defaults.set(untouchedStorageSentinel, forKey: ActivityStore.storageKey)

        store.move(id: "a", by: -1)
        store.move(id: "b", by: 1)
        store.move(id: "zzz", by: 1)
        XCTAssertEqual(store.activities.map(\.id), ["a", "b"])
        XCTAssertEqual(defaults.data(forKey: ActivityStore.storageKey), untouchedStorageSentinel,
                       "a move that changes nothing writes nothing")
    }
}
