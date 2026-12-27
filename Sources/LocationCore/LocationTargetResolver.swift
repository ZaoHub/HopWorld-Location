import Darwin
import Foundation
import HopWorldPluginSDK

enum LocationTargetStatus: String, Encodable {
    case disabled, pending, observed, stale, ambiguous
}

enum LocationTargetResolver {
    static let lifetime: TimeInterval = 15 * 60
    static let allowedClockDrift: TimeInterval = 30

    struct Result {
        let status: LocationTargetStatus
        let observation: PluginEgress?
        let expiresAt: Date?

        init(_ status: LocationTargetStatus, observation: PluginEgress? = nil, expiresAt: Date? = nil) {
            self.status = status
            self.observation = observation
            self.expiresAt = expiresAt
        }
    }

    typealias Sample = PluginRegionContext.Sample

    struct Selection {
        let status: LocationTargetStatus
        let sample: Sample?
        let expiresAt: Date?
        init(_ status: LocationTargetStatus, _ sample: Sample? = nil, until: Date? = nil) {
            self.status = status
            self.sample = sample
            expiresAt = until
        }
    }

    // The exact same conflict, freshness and accuracy policy applies to every route.
    static func select(_ samples: [Sample], now: Date) -> Selection {
        let newest = samples.filter {
            $0.observedAt <= now.addingTimeInterval(allowedClockDrift) && ($0.family == "IPv4" || $0.family == "IPv6")
        }.sorted { $0.observedAt > $1.observedAt }
        guard let first = newest.first else { return Selection(.pending) }
        func expiry(_ observation: Sample) -> Date { min(observation.observedAt, now).addingTimeInterval(lifetime) }
        guard expiry(first) > now else { return Selection(.stale) }
        if let other = newest.first(where: { $0.family != first.family }),
           expiry(other) > now, conflicts(first, other) {
            return Selection(.ambiguous, until: min(expiry(first), expiry(other)))
        }
        return Selection(.observed, first, until: expiry(first))
    }

    static func resolve(observations: [PluginEgress], followsApplication: Bool,
                        zones: [UUID: String] = [:], now: Date = .now) -> Result {
        guard followsApplication else { return Result(.disabled) }
        let candidates = observations.filter(validAddress).map {
            Sample(id: $0.id, applicationRef: "", countryCode: $0.countryCode, timeZone: zones[$0.id],
                   latitude: $0.latitude, longitude: $0.longitude, observedAt: $0.observedAt, family: $0.family,
                   country: $0.country, region: $0.region, city: $0.city)
        }
        let selected = select(candidates, now: now)
        guard let sample = selected.sample, let first = observations.first(where: { $0.id == sample.id }) else {
            return Result(selected.status, expiresAt: selected.expiresAt)
        }
        let observation = PluginEgress(
            ip: first.ip, family: first.family, country: first.country, city: first.city, observedAt: first.observedAt,
            region: first.region, latitude: validCoordinatePair(first) ? first.latitude : nil,
            longitude: validCoordinatePair(first) ? first.longitude : nil, countryCode: first.countryCode, id: first.id
        )
        return Result(.observed, observation: observation, expiresAt: selected.expiresAt)
    }

    private static func validAddress(_ observation: PluginEgress) -> Bool {
        switch observation.family {
        case "IPv4":
            var address = in_addr()
            return inet_pton(AF_INET, observation.ip, &address) == 1
        case "IPv6":
            var address = in6_addr()
            return inet_pton(AF_INET6, observation.ip, &address) == 1
        default:
            return false
        }
    }

    private static func validCoordinatePair(_ observation: PluginEgress) -> Bool {
        guard let latitude = observation.latitude, let longitude = observation.longitude else { return false }
        return (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    private static func conflicts(_ lhs: Sample, _ rhs: Sample) -> Bool {
        func comparable(_ value: String?) -> String? {
            guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        }
        func differs(_ a: String?, _ b: String?) -> Bool {
            guard let a = comparable(a), let b = comparable(b) else { return false }
            return a != b
        }
        let bothHaveCountries = comparable(lhs.countryCode) != nil && comparable(rhs.countryCode) != nil
        if bothHaveCountries ? differs(lhs.countryCode, rhs.countryCode) : differs(lhs.country, rhs.country) {
            return true
        }
        return differs(lhs.timeZone, rhs.timeZone) || differs(lhs.region, rhs.region) || differs(lhs.city, rhs.city)
    }
}
