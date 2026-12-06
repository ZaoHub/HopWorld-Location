import HopWorldPluginSDK

public enum LocationIdentity {
    public static let id = "com.hopworld.location"
    public static let name = "HopWorld-Location"
    public static let publisher = "HopWorld"
    public static let version = PluginVersion("1.0.0")!
    public static let capabilities = ["location.status", "location.followApplication", "location.restore"]
    public static let permissions: [PluginPermission] = [.connectionEvents, .egress]
    public static let routes = ["location.overview"]
}
