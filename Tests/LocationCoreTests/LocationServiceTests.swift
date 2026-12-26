import XCTest
import HopWorldPluginSDK
@testable import LocationCore

final class LocationServiceTests: XCTestCase {
    func testSafariAndChromeShareTheApprovedFixAndLoseItWhenRouteStopsMatching() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var service = LocationService(directory: directory)
        let reference = String(repeating: "ab", count: 32)
        let session = UUID()
        let now = Date()
        let exit = PluginEgress(ip: "192.0.2.1", family: "IPv4", country: "JP", city: "Tokyo", observedAt: now,
                                latitude: 35.6762, longitude: 139.6503, countryCode: "JP")
        try service.apply(["applicationRef": reference, "followsApplication": "true"])

        func event(_ judgment: PluginApplicationRoute.Judgment, sequence: UInt64) -> PluginConnectionEvent {
            let snapshot = PluginConnectionSnapshot(sessionId: session, generation: 1, sequence: sequence,
                connectionState: "connected", routeScope: .explicitProxyRoute, opaqueNodeId: nil,
                routePolicyRevision: 1, observedAt: now, supportedFamilies: ["IPv4"], observations: [exit])
            let route = PluginApplicationRoute(applicationRef: reference, captureMode: "applications", judgment: judgment,
                observationIds: [exit.id], sessionId: session, generation: 1, routePolicyRevision: 1)
            return PluginConnectionEvent(type: .egressObserved, payload: snapshot, applicationRoute: route)
        }
        func payload(_ values: [String: String], _ key: String) throws -> [String: Any] {
            let json = try XCTUnwrap(values[key])
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        }

        try service.receive(event(.matched, sequence: 1))
        let safari = try payload(service.values, "location.safari.v1")
        let chrome = try payload(service.values, "location.browser.v1")
        let fix = try XCTUnwrap(safari["fix"] as? [String: Double])
        let command = try XCTUnwrap(chrome["command"] as? [String: Any])
        let coordinates = try XCTUnwrap(command["params"] as? [String: Double])
        XCTAssertEqual(safari["bundleIdentifier"] as? String, "com.apple.Safari")
        XCTAssertEqual(command["method"] as? String, "Emulation.setGeolocationOverride")
        XCTAssertEqual(fix.filter { $0.key != "expiresAt" }, coordinates)
        XCTAssertEqual(fix["accuracy"], 10)
        XCTAssertEqual(coordinates["accuracy"], 10)
        XCTAssertEqual(fix["expiresAt"], chrome["expiresAt"] as? Double)

        try service.receive(event(.directByPolicy, sequence: 2))
        XCTAssertNil(try payload(service.values, "location.safari.v1")["fix"])
        XCTAssertNil(try payload(service.values, "location.browser.v1")["command"])
    }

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
