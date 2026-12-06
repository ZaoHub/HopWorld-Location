import Foundation
import HopWorldPluginSDK
import XCTest
@testable import LocationCore

final class LocationTargetResolverTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testRejectsConflictingFreshFamiliesWithoutSelectingAnExit() {
        let jp = observation("192.0.2.1", family: "IPv4", country: "JP", city: "Tokyo", age: 15)
        let nl = observation("2001:db8::1", family: "IPv6", country: "NL", city: "Amsterdam", age: 2)
        let result = resolve([jp, nl])
        XCTAssertEqual(result.status, .ambiguous)
        XCTAssertNil(result.observation)
        XCTAssertEqual(result.expiresAt, jp.observedAt.addingTimeInterval(900))
    }

    func testChoosesNewestMatchingRegionAndKeepsOriginalEvidenceID() {
        let v4 = observation("192.0.2.1", family: "IPv4", country: "NL", city: "Béek", age: 15)
        let v6 = observation("2001:db8::1", family: "IPv6", country: "nl", city: "Beek", age: 2)
        let result = resolve([v4, v6])
        XCTAssertEqual(result.status, .observed)
        XCTAssertEqual(result.observation?.id, v6.id)
        XCTAssertEqual(result.expiresAt, v6.observedAt.addingTimeInterval(900))
    }

    func testExpiredAndInvalidEvidenceCannotSetTheTarget() {
        let stale = observation("192.0.2.1", family: "IPv4", country: "JP", city: nil, age: 900)
        let mistakenFamily = observation("192.0.2.1", family: "IPv6", country: "JP", city: nil, age: 0)
        let future = observation("2001:db8::2", family: "IPv6", country: "JP", city: nil, age: -60)
        XCTAssertEqual(resolve([stale, mistakenFamily, future]).status, .stale)
        XCTAssertEqual(resolve([mistakenFamily, future]).status, .pending)
        XCTAssertEqual(LocationTargetResolver.resolve(observations: [stale], followsApplication: false, now: now).status,
                       .disabled)
    }

    func testDoesNotTreatExpiredOtherFamilyAsAConflictAndDropsInvalidCoordinates() {
        let stale = observation("192.0.2.1", family: "IPv4", country: "JP", city: nil, age: 910)
        let fresh = PluginEgress(ip: "2001:db8::2", family: "IPv6", country: "NL", city: nil, observedAt: now,
                                 latitude: .infinity, longitude: 120)
        let result = resolve([stale, fresh])
        XCTAssertEqual(result.status, .observed)
        XCTAssertEqual(result.observation?.id, fresh.id)
        XCTAssertNil(result.observation?.latitude)
        XCTAssertNil(result.observation?.longitude)
    }

    private func resolve(_ observations: [PluginEgress]) -> LocationTargetResolver.Result {
        LocationTargetResolver.resolve(observations: observations, followsApplication: true, now: now)
    }

    private func observation(_ ip: String, family: String, country: String, city: String?, age: TimeInterval) -> PluginEgress {
        PluginEgress(ip: ip, family: family, country: nil, city: city, observedAt: now.addingTimeInterval(-age),
                     countryCode: country)
    }
}
