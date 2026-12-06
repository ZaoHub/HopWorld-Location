import Foundation
import HopWorldPluginSDK

private struct LocationSnapshot: Encodable {
    let applicationRef: String?
    let followsApplication: Bool
    let target: PluginEgress?
    let generation: UInt64?
    let sequence: UInt64?
    let targetStatus: LocationTargetStatus
    let targetExpiresAt: Date?
}

private struct BrowserLocationPlan: Encodable {
    struct Command: Encodable {
        let method = "Emulation.setGeolocationOverride"
        let params: [String: Double]
    }

    let bundleIdentifiers = ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "org.chromium.Chromium"]
    let command: Command?
    let expiresAt: Date?

    init(target: LocationSnapshot) {
        // shortcut: fixed 5 km radius, upgrade when the exit observation carries its own accuracy.
        if target.targetStatus == .observed, let latitude = target.target?.latitude,
           let longitude = target.target?.longitude, let deadline = target.targetExpiresAt {
            command = Command(params: ["latitude": latitude, "longitude": longitude, "accuracy": 5_000])
            expiresAt = deadline
        } else {
            command = nil
            expiresAt = nil
        }
    }
}

struct LocationService: PluginService {
    private struct Configuration: Codable {
        var applicationRef: String?
        var followsApplication = false
    }

    private static let settingKeys: Set<String> = ["applicationRef", "followsApplication"]

    let id = LocationIdentity.id
    let version = LocationIdentity.version
    let capabilities = LocationIdentity.capabilities
    private var config = Configuration()
    private var event: PluginConnectionEvent?
    private let configurationURL: URL

    init(directory: URL? = nil) {
        let dataDirectory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HopWorld-Location", isDirectory: true)
        configurationURL = dataDirectory.appendingPathComponent("settings.json")
    }

    var values: [String: String] {
        let target = location
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(target),
              let browserPlan = try? encoder.encode(BrowserLocationPlan(target: target)) else { return [:] }
        return ["location.snapshot.v1": String(decoding: data, as: UTF8.self),
                "location.browser.v1": String(decoding: browserPlan, as: UTF8.self)]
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
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            config = Configuration()
        }
    }

    mutating func restore() throws {
        event = nil
    }

    mutating func receive(_ event: PluginConnectionEvent) throws {
        if let route = event.applicationRoute {
            guard route.generation == event.generation, route.sessionId == event.sessionId,
                  route.routePolicyRevision == event.payload.routePolicyRevision else {
                throw PluginFailure(.staleGeneration)
            }
        }
        self.event = event
    }

    mutating func apply(_ patch: [String: String]) throws {
        var updated = config
        guard !patch.isEmpty, Set(patch.keys).isSubset(of: Self.settingKeys) else {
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
        config = updated
    }
}

public func runLocationService(directory: URL? = nil) {
    PluginServiceHost.run(LocationService(directory: directory))
}
