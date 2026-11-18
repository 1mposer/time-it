import XCTest
@testable import TimeIt

/// The two Info.plists: Release (`Config/Info.plist`, what ships) and Debug
/// (`Config/Info-Debug.plist`, which alone may reach the local dev server).
/// Read from source, because the test run itself is always a Debug build.
final class InfoPlistTests: XCTestCase {

    private static let configDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Config")

    private func plist(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: Self.configDirectory.appendingPathComponent(name))
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    func testTheReleasePlistDoesNotAllowLocalNetworking() throws {
        let release = try plist("Info.plist")

        XCTAssertNil(release["NSAppTransportSecurity"], "Release never talks to a local server")
    }

    func testTheDebugPlistKeepsLocalNetworking() throws {
        let debug = try plist("Info-Debug.plist")
        let ats = try XCTUnwrap(debug["NSAppTransportSecurity"] as? [String: Any])

        XCTAssertEqual(ats["NSAllowsLocalNetworking"] as? Bool, true)
    }

    func testTheTwoPlistsDifferOnlyInLocalNetworking() throws {
        var debug = try plist("Info-Debug.plist")
        debug["NSAppTransportSecurity"] = nil

        XCTAssertEqual(NSDictionary(dictionary: debug), NSDictionary(dictionary: try plist("Info.plist")))
    }

    func testExportComplianceIsDeclaredNonExempt() throws {
        XCTAssertEqual(try plist("Info.plist")["ITSAppUsesNonExemptEncryption"] as? Bool, false)
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "ITSAppUsesNonExemptEncryption") as? Bool, false,
                       "the built app carries it too")
    }
}
