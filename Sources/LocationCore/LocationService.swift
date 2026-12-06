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

struct LocationService: PluginService {
    private struct Configuration: Codable {
        var applicationRef: String?
        var followsApplication = false
    }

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
        guard let data = try? JSONEncoder().encode(location) else { return [:] }
        return ["location.snapshot.v1": String(decoding: data, as: UTF8.self)]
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
        guard !patch.isEmpty, Set(patch.keys).isSubset(of: ["applicationRef", "followsApplication"]) else {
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
