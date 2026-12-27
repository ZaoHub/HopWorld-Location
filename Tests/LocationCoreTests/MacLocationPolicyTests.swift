import Foundation
import HopWorldPluginSDK
import XCTest
@testable import LocationCore

final class MacLocationPolicyTests: XCTestCase {
    private let now = Date()
    private let session = UUID()
    private var main: PluginEgress {
        PluginEgress(ip: "192.0.2.10", family: "IPv4", country: "Korea", city: "Seoul", observedAt: now,
                     latitude: 37.5665, longitude: 126.978, countryCode: "KR")
    }

    private func sample(_ country: String = "JP", _ zone: String = "Asia/Tokyo", _ lat: Double = 35.68,
                        _ lon: Double = 139.69, _ age: Double = 0, ref: String = "app") -> PluginRegionContext.Sample {
        .init(id: UUID(), applicationRef: ref, countryCode: country, timeZone: zone,
              latitude: lat, longitude: lon, observedAt: now.addingTimeInterval(-age))
    }

    private func event(_ samples: [PluginRegionContext.Sample]? = [], exits: [PluginEgress]? = nil,
                       zones: [UUID: String]? = nil, sequence: UInt64 = 1,
                       connected: Bool = true, scope: PluginRouteScope = .defaultTunnel) -> PluginConnectionEvent {
        let observations = exits ?? [main]
        let connection = PluginConnectionSnapshot(sessionId: session, generation: 2, sequence: sequence,
            connectionState: connected ? "connected" : "disconnected", routeScope: scope, opaqueNodeId: UUID(),
            routePolicyRevision: 1, observedAt: now, supportedFamilies: ["IPv4", "IPv6"], observations: observations)
        let context = PluginRegionContext(mainTimeZones: zones ?? Dictionary(uniqueKeysWithValues:
            observations.map { ($0.id, "Asia/Seoul") }), independent: samples)
        return .init(type: .egressObserved, payload: connection, regionContext: context)
    }

    private func patch(_ action: String = "on", _ sequence: Int = 1) -> [String: String] {
        ["macLocation": action, "macSession": session.uuidString, "macSequence": String(sequence)]
    }

    func testPreviewNeedsNoAppSelectionAndComparesAllFreshIndependentRegions() throws {
        var mac = MacLocationPolicy()
        let nearby = sample("KR", "Asia/Seoul", 37.46, 126.7)
        let distant = sample("KR", "Asia/Seoul", 35.18, 129.08)
        let wrongZone = sample("KR", "Asia/Tokyo", 37.56, 126.9)
        let wrongCountry = sample("JP", "Asia/Seoul", 37.56, 126.9)
        let stale = sample("US", "America/New_York", 40, -74, 901)
        let request = event([nearby, distant, wrongZone, wrongCountry, stale])
        let plan = try XCTUnwrap(mac.plan(for: request, now: now))
        XCTAssertEqual(plan.observationId, request.payload.observations.first?.id)
        XCTAssertEqual(plan.differences, [distant.id, wrongZone.id, wrongCountry.id])
        XCTAssertEqual(plan.prompt, .confirm)
        XCTAssertFalse(plan.enabled)
        XCTAssertNil(mac.plan(for: event(nil), now: now)?.prompt)
        XCTAssertThrowsError(try mac.apply(patch(), event: event(nil), now: now))
        XCTAssertThrowsError(try mac.apply(patch("on", 2), event: request, now: now))
        XCTAssertFalse(mac.enabled)
    }

    func testAdviceDeduplicationNodeSwitchPauseAndDisable() throws {
        var mac = MacLocationPolicy()
        let request = event([sample()])
        try mac.apply(patch(), event: request, now: now)
        XCTAssertTrue(mac.enabled)
        XCTAssertNil(mac.plan(for: request, now: now)?.prompt)
        XCTAssertNil(mac.plan(for: event([sample()], sequence: 2), now: now)?.prompt)
        let changed = event([sample(ref: "other")], sequence: 3)
        XCTAssertEqual(mac.plan(for: changed, now: now)?.prompt, .conflicts)
        try mac.apply(patch("acknowledge", 3), event: changed, now: now)
        XCTAssertNil(mac.plan(for: changed, now: now)?.prompt)
        let paused = mac.plan(for: event(connected: false), now: now)
        XCTAssertEqual(paused?.enabled, true)
        XCTAssertNil(paused?.observationId)
        try mac.apply(["macLocation": "off"], event: nil)
        XCTAssertFalse(mac.enabled)
    }

    func testRejectsAmbiguousStaleInvalidAndApproximateCoordinates() throws {
        let mac = MacLocationPolicy()
        let a = main, b = main
        let japan = PluginEgress(ip: "2001:db8::9", family: "IPv6", country: "JP", city: "Tokyo",
            observedAt: now, latitude: 35, longitude: 139, countryCode: "JP")
        for invalid in [event(exits: [a, japan]), event(exits: [a, b], zones: [a.id: "Asia/Seoul", b.id: "Asia/Tokyo"]),
                        event(connected: false), event(scope: .directByPolicy), event(scope: .unknown)] {
            XCTAssertNil(mac.plan(for: invalid, now: now)?.observationId)
        }
        for delta in [900.0, -31] {
            XCTAssertNil(mac.plan(for: event(), now: now.addingTimeInterval(delta))?.observationId)
        }
        for (lat, lon) in [(91.0, 0.0), (1, -181), (.nan, 12), (37.751, -97.822)] {
            let invalid = PluginEgress(ip: "192.0.2.3", family: "IPv4", country: nil, city: nil,
                                       observedAt: now, latitude: lat, longitude: lon)
            XCTAssertNil(mac.plan(for: event(exits: [invalid]), now: now)?.observationId)
        }
    }

    func testSessionStateDoesNotPersistAndRestoreDropsPlans() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var service = LocationService(directory: directory)
        try service.start()
        try service.receive(event())
        try service.apply(patch())
        let active = try XCTUnwrap(service.values["location.mac.v2"])
        XCTAssertTrue(active.contains("\"enabled\":true"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("settings-v2.json").path))
        try service.restore()
        XCTAssertNil(service.values["location.mac.v2"])
        try service.receive(event())
        let after = try XCTUnwrap(service.values["location.mac.v2"])
        XCTAssertTrue(after.contains("\"enabled\":false"))
    }

    func testFixedPositionsWithoutNodesAndSwitchIdentity() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var service = LocationService(directory: directory)
        try service.start()
        for app in ["com.apple.Safari", "com.google.Chrome"] {
            try service.apply(["fixedApps": app, "latitude": app == "com.apple.Safari" ? "0" : "37.45", "longitude": "126.70"])
        }
        func positions(_ service: LocationService) throws -> [String: FixedPosition] {
            let json = try XCTUnwrap(service.values["location.fixed.v2"])
            return try JSONDecoder().decode([String: FixedPosition].self, from: Data(json.utf8))
        }
        XCTAssertEqual(try positions(service)["com.apple.Safari"]?.latitude, 0)
        XCTAssertEqual(try positions(service)["com.google.Chrome"]?.latitude, 37.45)
        for bad in [["fixedApps":"invalid"], ["fixedApps":"mac","latitude":"1"],
                    ["fixedApps":"mac","latitude":"NaN","longitude":"0"],
                    ["fixedApps":"com.apple.Safari","latitude":"91","longitude":"0"],
                    ["fixedApps":"mac","latitude":"0","longitude":"181"],
                    ["fixedApps":"mac","followsApplication":"true"]] {
            XCTAssertThrowsError(try service.apply(bad))
        }
        try service.apply(["fixedApps":"mac","latitude":"37.45","longitude":"126.7"])
        let offline = event([sample()], exits: [], connected: false, scope: .unknown)
        try service.receive(offline)
        try service.apply(patch())
        XCTAssertThrowsError(try service.apply(["fixedApps":"mac"]))
        let active = try XCTUnwrap(service.values["location.mac.v2"])
        let plan = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(active.utf8)) as? [String:Any])
        XCTAssertEqual(plan["enabled"] as? Bool, true)
        XCTAssertNil(plan["observationId"])
        XCTAssertNil(plan["refreshNodeId"])
        XCTAssertEqual((plan["fixed"] as? [String: Double])?["latitude"], 37.45)
        XCTAssertEqual((plan["differences"] as? [String])?.count, 1)
        try service.apply(["macLocation":"off"])
        try service.apply(["fixedApps":"com.apple.Safari"])
        var restarted = LocationService(directory: directory)
        try restarted.start()
        XCTAssertEqual(try positions(restarted).count, 1)
        try restarted.receive(offline)
        XCTAssertThrowsError(try restarted.apply(patch()))
        let first = event(), second = event(sequence: 2)
        let mac = MacLocationPolicy()
        XCTAssertEqual(mac.plan(for: first)?.refreshNodeId, first.payload.opaqueNodeId)
        XCTAssertNotEqual(mac.plan(for: first)?.refreshNodeId, mac.plan(for: second)?.refreshNodeId)
    }

    func testConsistencyUsesOnlyRelativeMeasurementAndRequiresActiveSession() throws {
        var service = LocationService(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try service.receive(event())
        func check(_ d: Double, _ a: Double) throws -> String {
            try service.evaluate(["kind":"location.check.v2","session":session.uuidString,"distance":String(d),"accuracy":String(a)])
        }
        XCTAssertThrowsError(try check(0,10))
        try service.apply(patch())
        XCTAssertEqual(try check(0,10),"match")
        XCTAssertEqual(try check(8,5),"match")
        XCTAssertEqual(try check(12,5),"uncertain")
        XCTAssertEqual(try check(0,5000),"uncertain")
        XCTAssertEqual(try check(100,10),"different")
        XCTAssertThrowsError(try check(.nan,10))
        XCTAssertThrowsError(try check(0,-1))
        try service.apply(["macLocation":"off"])
        XCTAssertThrowsError(try check(1,1))
    }
}
