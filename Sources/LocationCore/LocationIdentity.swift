import HopWorldPluginSDK

public enum LocationIdentity {
    public static let id = "com.hopworld.location"
    public static let name = "HopWorld-Location"
    public static let publisher = "HopWorld"
    public static let version = PluginVersion("2.0.0")!
    public static let minimumHostVersion = PluginVersion("3.0.0")!
    public static let capabilities = ["location.routes.v2", "location.browser.v2", "location.fixed.v2", "location.mac.v2", "location.check.v2", "ui.panels.v1"]
    public static let requiredHostCapabilities: Set<String> = ["config.revision.v1", "policy.evaluate.v1", "ui.panels.v1", "routes.regions.v2", "location.execution.v2"]
    public static let permissions: [PluginPermission] = [.connectionEvents, .egress, .browserTest]
    public static let routes = ["location.overview"]
}
