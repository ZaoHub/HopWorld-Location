import CoreLocation
import Foundation
import HopWorldPluginSDK

/// Session state is deliberately excluded from settings.json. The host owns the
/// consent sheet and can only apply a fix by looking up one of its own observations.
struct MacLocationPolicy {
    struct Plan: Encodable {
        enum Prompt: String, Encodable { case confirm, conflicts }
        let sessionId: UUID
        let generation: UInt64
        let sequence: UInt64
        let enabled: Bool
        let observationId: UUID?
        let expiresAt: Date?
        let differences: [UUID]
        let prompt: Prompt?
        let advice = "以下应用的出口地区与 Mac 定位不一致。建议改为「跟随主节点」，或选择定位地区附近的节点。现有线路不会自动更改。"
    }

    private struct Region: Hashable {
        let country: String?
        let zone: String?
        let latitude: Int?
        let longitude: Int?

        init(_ country: String?, _ zone: String?, _ lat: Double?, _ lon: Double?) {
            self.country = country?.uppercased()
            self.zone = zone
            self.latitude = lat.flatMap { (-90...90).contains($0) ? Int(($0 * 10).rounded()) : nil }
            self.longitude = lon.flatMap { (-180...180).contains($0) ? Int(($0 * 10).rounded()) : nil }
        }
    }

    private struct Difference: Hashable {
        let main: Region
        let applicationRef: String
        let exit: Region
    }

    private(set) var enabled = false
    private var acknowledged: Set<Difference> = []

    mutating func apply(_ patch: [String: String], event: PluginConnectionEvent?, now: Date = .now) throws {
        if patch == ["macLocation": "off"] {
            self = Self()
            return
        }
        guard let action = patch["macLocation"], patch.count == 3,
              let event, patch["macSession"] == event.sessionId.uuidString,
              patch["macSequence"] == String(event.sequence),
              event.regionContext?.independent != nil,
              let target = Self.target(event, now: now)?.observation else { throw PluginFailure(.staleGeneration) }
        switch action {
        case "on" where !enabled: enabled = true
        case "acknowledge" where enabled: break
        default: throw PluginFailure(.invalidArgument)
        }
        acknowledged = Set(Self.differences(event, target, now: now).map(\.1))
    }

    func plan(for event: PluginConnectionEvent?, now: Date = .now) -> Plan? {
        guard let event, let context = event.regionContext else { return nil }
        let result = Self.target(event, now: now)
        let differences = result?.observation.map { Self.differences(event, $0, now: now) } ?? []
        let prompt: Plan.Prompt?
        if !enabled, context.independent != nil, result != nil {
            prompt = .confirm
        } else if enabled, differences.contains(where: { !acknowledged.contains($0.1) }) {
            prompt = .conflicts
        } else { prompt = nil }
        return Plan(sessionId: event.sessionId, generation: event.generation, sequence: event.sequence,
                    enabled: enabled, observationId: result?.observation?.id, expiresAt: result?.expiresAt,
                    differences: differences.map(\.0), prompt: prompt)
    }

    private static func target(_ event: PluginConnectionEvent, now: Date) -> LocationTargetResolver.Result? {
        let connection = event.payload
        guard let context = event.regionContext, event.type != .hostStopping,
              connection.connectionState == "connected", connection.opaqueNodeId != nil,
              connection.routeScope == .defaultTunnel || connection.routeScope == .explicitProxyRoute else { return nil }
        let fresh = connection.observations.filter { (-30..<900).contains(now.timeIntervalSince($0.observedAt)) }
        guard Set(fresh.compactMap { context.mainTimeZones[$0.id] }).count <= 1,
              Set(fresh.compactMap { $0.countryCode?.uppercased() }).count <= 1 else { return nil }
        let result = LocationTargetResolver.resolve(observations: fresh, followsApplication: true, now: now)
        guard let exit = result.observation, let lat = exit.latitude, let lon = exit.longitude else { return nil }
        // A country centroid is not an observed city.
        if exit.city?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false,
           abs(lat - 37.751) < 0.001, abs(lon + 97.822) < 0.001 { return nil }
        return result
    }

    private static func differences(_ event: PluginConnectionEvent, _ target: PluginEgress,
                                    now: Date) -> [(UUID, Difference)] {
        guard let context = event.regionContext, let routes = context.independent,
              let lat = target.latitude, let lon = target.longitude else { return [] }
        let main = Region(target.countryCode, context.mainTimeZones[target.id], lat, lon)
        let position = CLLocation(latitude: lat, longitude: lon)
        func differs(_ a: String?, _ b: String?) -> Bool {
            guard let a, let b, !a.isEmpty, !b.isEmpty else { return false }
            return a != b
        }
        return routes.compactMap { sample in
            guard (-30..<900).contains(now.timeIntervalSince(sample.observedAt)) else { return nil }
            let region = Region(sample.countryCode, sample.timeZone, sample.latitude, sample.longitude)
            if !differs(main.country, region.country), !differs(main.zone, region.zone) {
                guard let lat = sample.latitude, let lon = sample.longitude,
                      (-90...90).contains(lat), (-180...180).contains(lon),
                      position.distance(from: CLLocation(latitude: lat, longitude: lon)) > 100_000 else { return nil }
            }
            return (sample.id, Difference(main: main, applicationRef: sample.applicationRef, exit: region))
        }
    }
}
