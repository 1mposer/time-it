import XCTest
@testable import TimeIt

/// Pins the Settings copy the fresh-eyes pass ruled (spec row 2a, owner
/// 2026-11-12): the Notifications footer says what arrives and when, and the
/// city picker opened from the switch says why it opened.
final class SettingsCopyTests: XCTestCase {

    func testNotificationsFooterNamesDigestAndAlert() {
        XCTAssertEqual(SettingsCopy.notificationsFooter,
                       "A morning summary of your best hours, and an alert when a Perfect window opens.")
    }

    func testCityPickerFromSwitchShowsReason() {
        XCTAssertEqual(CityPickerReason.notifications.headline,
                       "Pick a city so alerts know where to look.")
    }

    func testCityPickerOpenedElsewhereShowsNoReason() {
        XCTAssertNil(CityPickerReason.headline(for: nil),
                     "the dashboard CTA and Set home location open the picker without a reason line")
        XCTAssertEqual(CityPickerReason.headline(for: .notifications),
                       "Pick a city so alerts know where to look.")
    }

    /// Fresh-eyes row 21a: the row carries the `location` glyph, aligned
    /// with the iconed "Set home location" row above it.
    func testUseCurrentLocationRowCarriesTheLocationGlyph() {
        XCTAssertEqual(SettingsCopy.useCurrentLocationSymbol, "location")
        XCTAssertNotNil(UIImage(systemName: SettingsCopy.useCurrentLocationSymbol))
    }

    /// Owner ruling 28: the provider credit, one plain row on the Credits page.
    func testWeatherCreditNamesTheProvider() {
        XCTAssertEqual(SettingsCopy.weatherCredit, "Weather data by Meteosource")
    }

    /// The Privacy Policy row opens the published policy page. The
    /// Release-archive build phase separately refuses the old placeholder host.
    func testPrivacyPolicyRowOpensThePublishedPolicy() {
        // Deliberate value pin: owner ruling 57
        XCTAssertEqual(SettingsCopy.privacyPolicyURL.absoluteString,
                       "https://1mposer.github.io/time-it-site/privacy.html")
    }

    /// Owner ruling 29: the row and both alerts, word for word.
    func testDeleteMyDataCopy() {
        XCTAssertEqual(SettingsCopy.deleteMyDataRow, "Delete my data")
        XCTAssertEqual(SettingsCopy.deleteConfirmationTitle, "Are you sure you want to delete all your data?")
        XCTAssertEqual(SettingsCopy.deleteConfirmationButton, "Delete")
        XCTAssertEqual(SettingsCopy.deleteCancelButton, "Cancel")
        XCTAssertEqual(SettingsCopy.deleteFailureTitle, "Couldn't delete your data")
        XCTAssertEqual(SettingsCopy.deleteFailureNothingDeletedMessage,
                       "Check your connection and try again. Nothing was deleted.")
        XCTAssertEqual(SettingsCopy.deleteFailureUnconfirmedMessage,
                       "Time it couldn't confirm the deletion. Check your connection and try again.")
        XCTAssertEqual(SettingsCopy.deleteFailureButton, "OK")
    }

    /// The new Settings page: the Privacy Policy row carries the lock, the
    /// Delete row the trash, and the Location Policy page its location glyph.
    func testSettingsGlyphsOfTheNewPage() {
        XCTAssertEqual(SettingsCopy.privacyPolicySymbol, "lock")
        XCTAssertEqual(SettingsCopy.deleteMyDataSymbol, "trash")
        XCTAssertEqual(SettingsCopy.locationPolicySymbol, "location")
    }

    /// The Notifications row reads On or Off beside its name.
    func testNotificationsValueReadsOnOrOff() {
        XCTAssertEqual(SettingsCopy.notificationsValue(isOn: true), "On")
        XCTAssertEqual(SettingsCopy.notificationsValue(isOn: false), "Off")
    }

    /// The Location Policy page keeps today's location paragraph, word for word.
    func testLocationPolicyKeepsTodaysParagraph() {
        XCTAssertEqual(SettingsCopy.locationPolicy,
                       "Time it uses your home location when set, otherwise your device location. Without either, it shows the last place it rated — or asks you to pick one.")
    }
}
