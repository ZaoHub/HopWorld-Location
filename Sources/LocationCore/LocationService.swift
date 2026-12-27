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

enum LocationPolicy {
    static let accuracy = 10.0
    static let browserLease: TimeInterval = 60
    static let chromium = ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "org.chromium.Chromium"]
    static let safari = "com.apple.Safari"
    static let browserIDs = Set(chromium + [safari])
    static let panels = [
        PluginPanelDescriptor(id: "mac", kind: "system", title: "Mac 定位",
            help: "跟随主节点出口的估算坐标。开启、关闭和切换主节点时自动刷新系统定位，影响所有有定位权限的应用。"),
        PluginPanelDescriptor(id: "browser", kind: "permission", title: "浏览器独立定位",
            help: "网页可使用指定坐标，或跟随节点的坐标、时区和语言。Mac 定位生效时自动暂停。关闭独立定位会断开网页定位并关闭跃界打开的临时浏览器窗口，已保存的坐标会保留。"),
        PluginPanelDescriptor(id: "fixed", kind: "coordinates", title: "指定坐标",
            help: "支持同时设置多个浏览器。普通应用共享 Mac 定位，指定坐标无需连接节点。"),
        PluginPanelDescriptor(id: "follow", kind: "applications", title: "跟随指定应用",
            help: "应用使用各自节点的出口位置。不同线路的观测互不替代。")
    ]
}

private struct BrowserFix: Encodable {
    let latitude: Double
    let longitude: Double
    let accuracy = LocationPolicy.accuracy
    let expiresAt: Date

    init?(_ lat: Double?, _ lon: Double?, _ expiry: Date?) {
        guard let lat, let lon, let expiry, FixedPosition(latitude: lat, longitude: lon).valid else { return nil }
        latitude = lat
        longitude = lon
        expiresAt = expiry
    }
}

private struct BrowserPlan: Encodable {
    let bundleIdentifiers = LocationPolicy.chromium
    let safari = LocationPolicy.safari
    let fix: BrowserFix?
    let fixed: [String: BrowserFix]
}

private struct RouteDecision: Encodable {
    let status: LocationTargetStatus
    let observationId: UUID?
    let expiresAt: Date?
    let fix: BrowserFix?

    init(_ choice: LocationTargetResolver.Selection) {
        status = choice.status
        observationId = choice.sample?.id
        expiresAt = choice.expiresAt
        fix = BrowserFix(choice.sample?.latitude, choice.sample?.longitude, choice.expiresAt)
    }
}

private struct LocationSnapshot: Encodable {
    let applicationRefs: [String]
    let followsApplication: Bool
    let target: PluginEgress?
    let sessionId: UUID?
    let generation: UInt64?
    let sequence: UInt64?
    let targetStatus: LocationTargetStatus
    let targetExpiresAt: Date?
    let independent: [String: RouteDecision]
}

struct LocationService: PluginService {
    private struct Configuration: Codable, Equatable {
        var applicationRefs: [String] = []
        var followsApplication = false
        var fixedBrowsers: [String: FixedPosition] = [:]
    }

    let id = LocationIdentity.id
    let version = LocationIdentity.version
    let capabilities = LocationIdentity.capabilities
    let requiredHostCapabilities = LocationIdentity.requiredHostCapabilities
    private var config = Configuration()
    private var event: PluginConnectionEvent?
    private var mac = MacLocationPolicy()
    private let configurationURL: URL

    init(directory: URL? = nil) {
        let dataDirectory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HopWorld-Location", isDirectory: true)
        configurationURL = dataDirectory.appendingPathComponent("settings-v2.json")
    }

    func negotiate(_ handshake: PluginHandshake) throws {
        guard handshake.hostVersion >= LocationIdentity.minimumHostVersion else { throw PluginFailure(.hostTooOld) }
    }

    var values: [String: String] {
        let now = Date()
        let target = resolve(now)
        // Candidates remain valid while macOS requests consent. Only the host sees the actual system handoff.
        let fix = BrowserFix(target.target?.latitude, target.target?.longitude, target.targetExpiresAt)
        let fixed = config.fixedBrowsers.compactMapValues {
            BrowserFix($0.latitude, $0.longitude, now.addingTimeInterval(LocationPolicy.browserLease))
        }
        let encoder = JSONEncoder()
        func json<T: Encodable>(_ value: T) throws -> String { String(decoding: try encoder.encode(value), as: UTF8.self) }
        do {
            var values = try [
                "location.routes.v2": json(target),
                "location.browser.v2": json(BrowserPlan(fix: fix, fixed: fixed)),
                "location.fixed.v2": json(config.fixedBrowsers),
                PluginPanelDescriptor.capability: json(LocationPolicy.panels)
            ]
            if let plan = mac.plan(for: event, now: now) { values["location.mac.v2"] = try json(plan) }
            return values
        } catch { return [:] }
    }

    private func resolve(_ now: Date) -> LocationSnapshot {
        let route = event?.applicationRoute
        let following = config.followsApplication && event?.payload.connectionState == "connected"
            && event?.payload.routeScope == .explicitProxyRoute && event?.type != .hostStopping
        let allowed = Set(config.applicationRefs)
        let main = following && route?.applicationRef.map(allowed.contains) == true
            && route?.judgment == .matched
        let candidates = main ? event?.payload.observations.filter { route?.observationIds.contains($0.id) == true } ?? [] : []
        let result = LocationTargetResolver.resolve(observations: candidates, followsApplication: config.followsApplication,
                                                    zones: event?.regionContext?.mainTimeZones ?? [:], now: now)
        let samples = following ? event?.regionContext?.routes?.filter { allowed.contains($0.applicationRef) } ?? [] : []
        let independent = Dictionary(grouping: samples, by: \.applicationRef).mapValues {
            RouteDecision(LocationTargetResolver.select($0, now: now))
        }
        return LocationSnapshot(applicationRefs: config.applicationRefs, followsApplication: config.followsApplication,
            target: result.observation, sessionId: event?.sessionId, generation: event?.generation, sequence: event?.sequence,
            targetStatus: result.status, targetExpiresAt: result.expiresAt, independent: independent)
    }

    func evaluate(_ inputs: [String: String]) throws -> String {
        // No raw system coordinates, trace or storage. Only evaluate the current approved measurement.
        guard inputs.count == 4, inputs["kind"] == "location.check.v2", mac.enabled,
              let plan = mac.plan(for: event), inputs["session"] == plan.sessionId.uuidString,
              plan.expiresAt.map({ $0 > Date() }) == true,
              let distance = inputs["distance"].flatMap(Double.init), distance.isFinite, distance >= 0,
              let accuracy = inputs["accuracy"].flatMap(Double.init), accuracy.isFinite, accuracy > 0 else {
            throw PluginFailure(.invalidArgument)
        }
        if distance <= plan.accuracy && accuracy <= plan.accuracy { return "match" }
        if distance > plan.accuracy + accuracy { return "different" }
        return "uncertain"
    }

    mutating func start() throws {
        do {
            config = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: configurationURL))
            guard Self.valid(config.applicationRefs) else { throw PluginFailure(.invalidArgument) }
            config.fixedBrowsers = config.fixedBrowsers.filter { LocationPolicy.browserIDs.contains($0.key) && $0.value.valid }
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
                  route.routePolicyRevision == event.payload.routePolicyRevision else { throw PluginFailure(.staleGeneration) }
        }
        if event.type == .hostStopping {
            mac = MacLocationPolicy()
        } else if event.regionContext?.independent == nil {
            mac.endSession()
        }
        self.event = event
    }

    private static func valid(_ references: [String]) -> Bool {
        references.count <= 1000 && Set(references).count == references.count && references.allSatisfy {
            $0.utf8.count == 64 && $0.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil
        }
    }

    mutating func apply(_ patch: [String: String]) throws {
        if patch["macLocation"] != nil {
            try mac.apply(patch, event: event)
            return
        }
        var updated = config
        var nextMac = mac
        if let raw = patch["fixedApps"] {
            let targets = raw.components(separatedBy: ",")
            guard !targets.isEmpty, Set(targets).count == targets.count,
                  Set(targets).isSubset(of: LocationPolicy.browserIDs.union(["mac"])) else { throw PluginFailure(.invalidArgument) }
            let position = try FixedPosition.parse(patch)
            for id in targets {
                if id == "mac" { try nextMac.select(position) }
                else { updated.fixedBrowsers[id] = position }
            }
        } else {
            guard !patch.isEmpty, Set(patch.keys).isSubset(of: ["applicationRefs", "followsApplication"]) else {
                throw PluginFailure(.invalidArgument)
            }
            if let list = patch["applicationRefs"] {
                let refs = list.isEmpty ? [] : list.components(separatedBy: ",")
                guard Self.valid(refs) else { throw PluginFailure(.invalidArgument) }
                updated.applicationRefs = refs
            }
            if let follows = patch["followsApplication"] {
                guard follows == "true" || follows == "false" else { throw PluginFailure(.invalidArgument) }
                updated.followsApplication = follows == "true"
            }
            if updated.applicationRefs.isEmpty { updated.followsApplication = false }
        }
        // Validate the entire batch, then commit one file and one session revision.
        if updated != config {
            let directory = configurationURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let staging = directory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: staging) }
            try JSONEncoder().encode(updated).write(to: staging, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staging.path)
            if rename(staging.path, configurationURL.path) != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        config = updated
        mac = nextMac
    }
}

public func runLocationService(directory: URL? = nil) {
    PluginServiceHost.run(LocationService(directory: directory))
}
