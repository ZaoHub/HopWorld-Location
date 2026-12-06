import XCTest
@testable import LocationCore

final class LocationServiceTests: XCTestCase {
    func testLegacyBrowserSettingPreservesApplicationSelection() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reference = String(repeating: "ab", count: 32)
        let data = try JSONSerialization.data(withJSONObject: [
            "applicationRef": reference, "followsApplication": true, "browser": "chrome"
        ])
        let settings = directory.appendingPathComponent("settings.json")
        try data.write(to: settings)

        var service = LocationService(directory: directory)
        try service.start()
        let snapshot = try XCTUnwrap(service.values["location.snapshot.v1"])
        let values = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(snapshot.utf8)) as? [String: Any])
        XCTAssertEqual(values["applicationRef"] as? String, reference)
        XCTAssertEqual(values["followsApplication"] as? Bool, true)
        XCTAssertNil(values["browserPhase"])
    }
}
