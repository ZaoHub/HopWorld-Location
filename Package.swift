// swift-tools-version: 5.9
import Foundation
import PackageDescription

let environment = ProcessInfo.processInfo.environment
let sdkOverride = environment["HOPWORLD_PLUGIN_SDK_PATH"]
let sdkURL = environment["HOPWORLD_PLUGIN_SDK_URL"]
let sdkVersion = environment["HOPWORLD_PLUGIN_SDK_VERSION"]

let sdkPackage: Package.Dependency
let sdkIdentity: String
if let sdkURL, let sdkVersion, let exactVersion = Version(sdkVersion),
   let url = URL(string: sdkURL), url.scheme != nil,
   !url.lastPathComponent.isEmpty, sdkOverride == nil {
    let repository = url.lastPathComponent
    sdkIdentity = (repository.hasSuffix(".git") ? String(repository.dropLast(4)) : repository).lowercased()
    sdkPackage = .package(url: sdkURL, exact: exactVersion)
} else if sdkURL == nil, sdkVersion == nil {
    sdkIdentity = "HopWorldPluginSDK"
    sdkPackage = .package(name: sdkIdentity, path: sdkOverride ?? "../HopWorld/Plugins")
} else {
    fatalError("Use HOPWORLD_PLUGIN_SDK_PATH, or supply both HOPWORLD_PLUGIN_SDK_URL and HOPWORLD_PLUGIN_SDK_VERSION.")
}

let sdk = Target.Dependency.product(name: "HopWorldPluginSDK", package: sdkIdentity)

let package = Package(
    name: "HopWorldLocation",
    platforms: [.macOS(.v13)],
    dependencies: [sdkPackage],
    targets: [
        .target(name: "LocationCore", dependencies: [sdk]),
        .executableTarget(name: "HopWorldLocationService", dependencies: ["LocationCore"]),
        .executableTarget(name: "LocationReleaseTool", dependencies: ["LocationCore", sdk]),
        .testTarget(name: "LocationCoreTests", dependencies: ["LocationCore", sdk])
    ]
)
