import HopWorldPluginSDK

public enum LocationIdentity {
    public static let id = "com.hopworld.location"
    public static let name = "HopWorld-Location"
    public static let publisher = "HopWorld"
    public static let version = PluginVersion("1.1.0")!
    public static let minimumHostVersion = PluginVersion("2.1.1")!
    public static let capabilities = ["location.status", "location.followApplication", "location.browser.plan", "location.restore", "location.mac.v1", "location.fixed.v1", "location.mac.refresh.v1"]
    public static let permissions: [PluginPermission] = [.connectionEvents, .egress, .browserTest]
    public static let routes = ["location.overview"]
}
