import Foundation
import HopWorldPluginSDK

struct FixedPosition: Codable, Equatable {
    let latitude: Double
    let longitude: Double

    var valid: Bool { (-90...90).contains(latitude) && (-180...180).contains(longitude) }

    static func parse(_ patch: [String: String]) throws -> Self? {
        if patch.count == 1 { return nil }
        guard patch.count == 3, let lat = patch["latitude"].flatMap(Double.init),
              let lon = patch["longitude"].flatMap(Double.init) else { throw PluginFailure(.invalidArgument) }
        let position = Self(latitude: lat, longitude: lon)
        guard position.valid else { throw PluginFailure(.invalidArgument) }
        return position
    }
}

private struct LocationSnapshot: Encodable {
    let applicationRef: String?
    let followsApplication: Bool
    let target: PluginEgress?
    let generation: UInt64?
    let sequence: UInt64?
    let targetStatus: LocationTargetStatus
    let targetExpiresAt: Date?
}

private struct BrowserLocationFix: Encodable {
    let latitude: Double
    let longitude: Double
    // shortcut: fixed 5 km radius, upgrade when the exit observation carries its own accuracy.
    let accuracy = 5_000.0
    let expiresAt: Date

    init?(target: LocationSnapshot) {
        guard target.targetStatus == .observed, let latitude = target.target?.latitude,
              let longitude = target.target?.longitude, let expiresAt = target.targetExpiresAt else { return nil }
        self.latitude = latitude
        self.longitude = longitude
        self.expiresAt = expiresAt
    }
}

private struct BrowserLocationPlan: Encodable {
    struct Command: Encodable {
        let method = "Emulation.setGeolocationOverride"
        let params: [String: Double]
    }

    static let supported = ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "org.chromium.Chromium"]
    let bundleIdentifiers = Self.supported
    let command: Command?
    let expiresAt: Date?

    init(fix: BrowserLocationFix?) {
        command = fix.map { Command(params: ["latitude": $0.latitude, "longitude": $0.longitude, "accuracy": $0.accuracy]) }
        expiresAt = fix?.expiresAt
    }
}

private struct SafariLocationPlan: Encodable {
    let bundleIdentifier = "com.apple.Safari"
    let fix: BrowserLocationFix?
}

struct LocationService: PluginService {
    private struct Configuration: Codable {
        var applicationRef: String?
        var followsApplication = false
        var fixedBrowsers: [String: FixedPosition]?
    }

    private static let browserIDs = Set(BrowserLocationPlan.supported + ["com.apple.Safari"])
    private static let settingKeys: Set<String> = ["applicationRef", "followsApplication"]

    let id = LocationIdentity.id
    let version = LocationIdentity.version
    let capabilities = LocationIdentity.capabilities
    private var config = Configuration()
    private var event: PluginConnectionEvent?
    private var mac = MacLocationPolicy()
    private let configurationURL: URL

    init(directory: URL? = nil) {
        let dataDirectory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HopWorld-Location", isDirectory: true)
        configurationURL = dataDirectory.appendingPathComponent("settings.json")
    }

    var values: [String: String] {
        let target = location
        let fix = mac.enabled ? nil : BrowserLocationFix(target: target)
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(target),
              let browserPlan = try? encoder.encode(BrowserLocationPlan(fix: fix)),
              let safariPlan = try? encoder.encode(SafariLocationPlan(fix: fix)) else { return [:] }
        var values = ["location.snapshot.v1": String(decoding: data, as: UTF8.self),
                "location.browser.v1": String(decoding: browserPlan, as: UTF8.self),
                "location.safari.v1": String(decoding: safariPlan, as: UTF8.self)]
        // Keep the fixed positions separate from route evidence and legacy browser plans.
        if let data = try? encoder.encode(config.fixedBrowsers ?? [:]) {
            values["location.fixed.v1"] = String(decoding: data, as: UTF8.self)
        }
        if let plan = mac.plan(for: event), let data = try? encoder.encode(plan) {
            values["location.mac.v1"] = String(decoding: data, as: UTF8.self)
        }
        return values
    }

    private var location: LocationSnapshot {
        let route = event?.applicationRoute
        let eligible = config.followsApplication && config.applicationRef != nil
            && route?.applicationRef == config.applicationRef && route?.judgment == .matched
            && event?.payload.connectionState == "connected" && event?.payload.routeScope == .explicitProxyRoute
        let candidates = eligible ? event?.payload.observations.filter { route?.observationIds.contains($0.id) == true } ?? [] : []
        let result = LocationTargetResolver.resolve(observations: candidates, followsApplication: config.followsApplication)
        return LocationSnapshot(applicationRef: config.applicationRef, followsApplication: config.followsApplication,
                                target: result.observation, generation: event?.generation, sequence: event?.sequence,
                                targetStatus: result.status, targetExpiresAt: result.expiresAt)
    }

    mutating func start() throws {
        do {
            config = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: configurationURL))
            config.fixedBrowsers = config.fixedBrowsers?.filter { Self.browserIDs.contains($0.key) && $0.value.valid }
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            config = Configuration()
        }
    }

    mutating func restore() throws {
        mac = MacLocationPolicy()
        event = nil
    }

    mutating func receive(_ event: PluginConnectionEvent) throws {
        if let route = event.applicationRoute {
            guard route.generation == event.generation, route.sessionId == event.sessionId,
                  route.routePolicyRevision == event.payload.routePolicyRevision else {
                throw PluginFailure(.staleGeneration)
            }
        }
        if event.type == .hostStopping {
            mac = MacLocationPolicy()
        } else if event.regionContext?.independent == nil {
            mac.endSession()
        }
        self.event = event
    }

    mutating func apply(_ patch: [String: String]) throws {
        if patch["macLocation"] != nil {
            try mac.apply(patch, event: event)
            return
        }
        var updated = config
        if let identifier = patch["fixedApp"] {
            let position = try FixedPosition.parse(patch)
            if identifier == "mac" {
                try mac.select(position)
                return
            }
            guard Self.browserIDs.contains(identifier) else { throw PluginFailure(.invalidArgument) }
            var browsers = config.fixedBrowsers ?? [:]
            browsers[identifier] = position
            updated.fixedBrowsers = browsers.isEmpty ? nil : browsers
        } else if patch.isEmpty || !Set(patch.keys).isSubset(of: Self.settingKeys) {
            throw PluginFailure(.invalidArgument)
        }
        if let reference = patch["applicationRef"] {
            guard reference.isEmpty || reference.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil
            else { throw PluginFailure(.invalidArgument) }
            updated.applicationRef = reference.isEmpty ? nil : reference
        }
        if let follows = patch["followsApplication"] {
            guard follows == "true" || follows == "false" else { throw PluginFailure(.invalidArgument) }
            updated.followsApplication = follows == "true"
        }
        if updated.applicationRef == nil { updated.followsApplication = false }
        let file = configurationURL
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(updated).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        config = updated
    }
}

public func runLocationService(directory: URL? = nil) {
    PluginServiceHost.run(LocationService(directory: directory))
}
