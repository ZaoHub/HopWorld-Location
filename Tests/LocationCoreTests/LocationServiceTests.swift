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
        let independent = String(repeating: "cd", count: 32)
        try service.apply(["applicationRefs": independent + "," + reference, "followsApplication": "true"])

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
        let browser = try payload(service.values, "location.browser.v2")
        let fix = try XCTUnwrap(browser["fix"] as? [String: Double])
        XCTAssertEqual(browser["safari"] as? String, "com.apple.Safari")
        XCTAssertTrue((browser["bundleIdentifiers"] as? [String])?.contains("com.google.Chrome") == true)
        XCTAssertEqual(fix["accuracy"], 10)
        XCTAssertEqual(fix["latitude"], exit.latitude)
        XCTAssertEqual(fix["longitude"], exit.longitude)
        try service.receive(event(.directByPolicy, sequence: 2))
        XCTAssertNil(try payload(service.values, "location.browser.v2")["fix"])
    }

    func testAllRoutesUseSameConflictPolicyAndCannotBorrowAnotherApplicationsPosition() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var service = LocationService(directory: directory)
        let a = String(repeating: "a", count: 64), b = String(repeating: "b", count: 64)
        try service.apply(["applicationRefs": a + "," + b, "followsApplication": "true"])
        let now = Date()
        let v4 = PluginEgress(ip: "192.0.2.1", family: "IPv4", country: "KR", city: "Seoul",
            observedAt: now.addingTimeInterval(-2), latitude: 37.56, longitude: 126.97, countryCode: "KR")
        let v6 = PluginEgress(ip: "2001:db8::1", family: "IPv6", country: "KR", city: "Busan",
            observedAt: now, latitude: 35.18, longitude: 129.07, countryCode: "KR")
        func sample(_ exit: PluginEgress, _ ref: String) -> PluginRegionContext.Sample {
            .init(id: exit.id, applicationRef: ref, countryCode: exit.countryCode, timeZone: "Asia/Seoul",
                  latitude: exit.latitude, longitude: exit.longitude, observedAt: exit.observedAt,
                  family: exit.family, country: exit.country, city: exit.city)
        }
        let snapshot = PluginConnectionSnapshot(sessionId: UUID(), generation: 1, sequence: 1,
            connectionState: "connected", routeScope: .explicitProxyRoute, opaqueNodeId: UUID(),
            routePolicyRevision: 1, observedAt: now, supportedFamilies: ["IPv4","IPv6"], observations: [v4,v6])
        let route = PluginApplicationRoute(applicationRef: a, captureMode: "applications", judgment: .matched,
            observationIds: [v4.id,v6.id], sessionId: snapshot.sessionId, generation: 1, routePolicyRevision: 1)
        let regions = PluginRegionContext(mainTimeZones: [:], independent: [sample(v6, b)],
            routes: [sample(v4,a),sample(v6,a),sample(v4,b),sample(v6,"other")])
        try service.receive(.init(type: .egressObserved, payload: snapshot, applicationRoute: route, regionContext: regions))
        let data = try XCTUnwrap(service.values["location.routes.v2"])
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any])
        XCTAssertEqual(result["targetStatus"] as? String, "ambiguous")
        let independent = try XCTUnwrap(result["independent"] as? [String: [String:Any]])
        XCTAssertNil(independent["other"])
        XCTAssertEqual(independent[a]?["status"] as? String, "ambiguous")
        XCTAssertNil(independent[a]?["fix"])
        XCTAssertEqual(independent[b]?["status"] as? String, "observed")
        XCTAssertEqual((independent[b]?["fix"] as? [String: Double])?["latitude"], v4.latitude)
        XCTAssertFalse(data.contains(v4.ip))
        try service.apply(["followsApplication":"false"])
        XCTAssertFalse(try XCTUnwrap(service.values["location.routes.v2"]).contains("observationId"))
    }

    func testBatchIsAtomicAcrossSessionAndPersistentSettings() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var service = LocationService(directory: dir)
        func batch(_ ids: String, _ lat: String) -> [String:String] {
            ["fixedApps":ids,"latitude":lat,"longitude":"126.7"]
        }
        try service.apply(batch("mac,com.apple.Safari,com.google.Chrome","37.5"))
        for invalid in ["com.apple.Safari,unknown","mac,mac","com.apple.Safari,",""] {
            XCTAssertThrowsError(try service.apply(batch(invalid,"31.0")))
        }
        XCTAssertThrowsError(try service.apply(["applicationRefs": "bad"]))
        var restarted = LocationService(directory: dir)
        try restarted.start()
        let raw = try XCTUnwrap(restarted.values["location.fixed.v2"])
        let fixed = try JSONDecoder().decode([String:FixedPosition].self, from: Data(raw.utf8))
        XCTAssertEqual(fixed.count, 2)
        XCTAssertTrue(fixed.values.allSatisfy { $0.latitude == 37.5 })
        XCTAssertNil(fixed["mac"])
        XCTAssertThrowsError(try restarted.apply(["fixedApp":"com.apple.Safari"]))
    }

    func testNegotiationAndUnavailableHost() throws {
        let service = LocationService()
        XCTAssertEqual(service.version.rawValue,"2.0.0")
        XCTAssertThrowsError(try service.negotiate(.init(hostVersion: PluginVersion("2.1.1")!)))
        XCTAssertNoThrow(try service.negotiate(.init(hostVersion: PluginVersion("3.0.0")!, hostCapabilities: service.requiredHostCapabilities)))
    }
    func testFailedWriteDoesNotChangeMacSessionOrBrowserDrafts() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        var service = LocationService(directory: path)
        let snapshot = PluginConnectionSnapshot(sessionId: UUID(), generation: 1, sequence: 1,
            connectionState: "disconnected", routeScope: .unknown, opaqueNodeId: nil,
            routePolicyRevision: 1, observedAt: .now, supportedFamilies: [], observations: [])
        try service.receive(.init(type: .connectionDisconnected, payload: snapshot,
                                 regionContext: .init(mainTimeZones: [:], independent: [])))
        try service.apply(["fixedApps":"mac", "latitude":"37","longitude":"127"])
        // A regular file instead of the settings directory makes the commit fail after validation.
        try Data([0]).write(to: path)
        XCTAssertThrowsError(try service.apply(["fixedApps":"mac,com.apple.Safari","latitude":"31","longitude":"120"]))
        let json = try XCTUnwrap(service.values["location.mac.v2"])
        let plan = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual((plan["fixed"] as? [String: Double])?["latitude"],37)
        XCTAssertEqual(service.values["location.fixed.v2"],"{}")
    }
}
