import XCTest
@testable import TimeIt

/// The bundled privacy manifest (`PrivacyInfo.xcprivacy`, owner ruling 35):
/// exactly the collected data types the app sends, each for App
/// Functionality only, never linked, never tracking. Read from the app
/// bundle the tests are hosted in — the file that actually ships.
final class PrivacyManifestTests: XCTestCase {

    private func bundledManifest() throws -> [String: Any] {
        let manifestURL = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
                                        "the manifest is bundled with the app")
        let data = try Data(contentsOf: manifestURL)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private func collectedDataEntries() throws -> [[String: Any]] {
        try XCTUnwrap(try bundledManifest()["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
    }

    func testTheManifestDeclaresExactlyTheDataTheAppSends() throws {
        let declaredTypes = try collectedDataEntries().compactMap { $0["NSPrivacyCollectedDataType"] as? String }

        // Coarse Location: the home sent with a device snapshot and a rating.
        // Device ID: the install ID. Other User Content: suggestions and
        // Activity profiles. Other Diagnostic Data: the app version, build
        // and iOS version sent with a suggestion. No Product Interaction.
        XCTAssertEqual(Set(declaredTypes), [
            "NSPrivacyCollectedDataTypeCoarseLocation",
            "NSPrivacyCollectedDataTypeDeviceID",
            "NSPrivacyCollectedDataTypeOtherUserContent",
            "NSPrivacyCollectedDataTypeOtherDiagnosticData",
        ])
        XCTAssertEqual(declaredTypes.count, Set(declaredTypes).count, "each type is declared once")
    }

    func testEveryEntryIsAppFunctionalityOnlyUnlinkedAndNotTracking() throws {
        for entry in try collectedDataEntries() {
            let dataType = entry["NSPrivacyCollectedDataType"] as? String ?? "?"
            XCTAssertEqual(entry["NSPrivacyCollectedDataTypeLinked"] as? Bool, false, "\(dataType) is not linked")
            XCTAssertEqual(entry["NSPrivacyCollectedDataTypeTracking"] as? Bool, false, "\(dataType) is not tracking")
            XCTAssertEqual(entry["NSPrivacyCollectedDataTypePurposes"] as? [String],
                           ["NSPrivacyCollectedDataTypePurposeAppFunctionality"],
                           "\(dataType) is for App Functionality only")
        }
    }

    func testTheAppDoesNotTrack() throws {
        let manifest = try bundledManifest()

        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((manifest["NSPrivacyTrackingDomains"] as? [String])?.isEmpty, true)
    }
}
