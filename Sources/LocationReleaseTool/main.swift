import CryptoKit
import Foundation
import HopWorldPluginSDK
import LocationCore

@main
enum LocationReleaseTool {
    static func main() {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            switch args.first {
            case "identity" where args.count == 1:
                print("\(LocationIdentity.id) \(LocationIdentity.version.rawValue)")
            case "seal" where args.count >= 9:
                try seal(args)
            case "verify" where args.count == 5:
                guard let key = Data(base64Encoded: args[4]) else { throw Failure("公钥格式无效") }
                try verify(directory(args[1]), team: args[2], keyID: args[3], publicKey: key)
                print("清单签名、发行标识和所有资产摘要通过校验")
            case "check-notary" where args.count == 2:
                let report = try JSONDecoder().decode(NotaryReport.self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
                guard report.status == "Accepted" else {
                    let id = report.id ?? "未提供"
                    throw Failure("Apple 公证状态为 \(report.status)，提交 ID \(id)")
                }
            case "move" where args.count == 3:
                try FileManager.default.moveItem(at: directory(args[1]), to: directory(args[2]))
            default:
                throw Failure("请使用 identity、seal、verify、check-notary 或 move")
            }
        } catch {
            FileHandle.standardError.write(Data(("发行预检失败：\(error.localizedDescription)\n").utf8))
            exit(EXIT_FAILURE)
        }
    }

    private struct NotaryReport: Decodable {
        let status: String
        let id: String?
    }

    private static func seal(_ args: [String]) throws {
        let output = directory(args[1])
        let team = args[2], keyID = args[3]
        guard let minimum = PluginVersion(args[4]), let maximum = PluginVersion(args[5]), minimum <= maximum,
              minimum.isStable, maximum.isStable else { throw Failure("Host 兼容版本范围无效") }
        guard minimum >= LocationIdentity.minimumHostVersion else {
            throw Failure("定位插件要求 Host \(LocationIdentity.minimumHostVersion.rawValue) 或更新版本")
        }
        let mode = args[6]
        let architectures = Array(args.dropFirst(8)).sorted()
        guard !architectures.isEmpty, Set(architectures).count == architectures.count,
              Set(architectures).isSubset(of: ["arm64", "x86_64"]), !keyID.isEmpty else {
            throw Failure("发行架构或签名密钥 ID 无效")
        }
        let key: Curve25519.Signing.PrivateKey
        switch mode {
        case "release":
            guard team.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil, team != "DEVELOPMNT" else {
                throw Failure("需要实际的 Developer ID Team ID")
            }
            key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: URL(fileURLWithPath: args[7])))
        case "development" where team == "DEVELOPMNT"
            && keyID.range(of: #"^[a-z0-9][a-z0-9.-]{0,63}$"#, options: .regularExpression) != nil:
            if let existing = ProcessInfo.processInfo.environment["HOPWORLD_PLUGIN_DEV_SIGNING_KEY_FILE"], !existing.isEmpty {
                guard ProcessInfo.processInfo.environment["HOPWORLD_PLUGIN_DEV_KEY_FILE"] == nil else {
                    throw Failure("不能同时指定已有密钥和新密钥输出")
                }
                key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: URL(fileURLWithPath: existing)))
            } else {
                key = Curve25519.Signing.PrivateKey()
            }
            if let path = ProcessInfo.processInfo.environment["HOPWORLD_PLUGIN_DEV_KEY_FILE"], !path.isEmpty {
                let file = URL(fileURLWithPath: path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try key.rawRepresentation.write(to: file, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
            }
        default:
            throw Failure("签名模式无效")
        }
        try writeJSON(sbom(), to: output.appendingPathComponent("sbom.spdx.json"))
        let assets = architectures.map { "service-\($0)" } + ["licenses.txt", "sbom.spdx.json"]
        let digests = try Dictionary(uniqueKeysWithValues: assets.map { ($0, try digest(output.appendingPathComponent($0))) })
        var manifest: [String: Any] = [
            "schemaVersion": PluginWire.schemaVersion, "id": LocationIdentity.id, "name": LocationIdentity.name,
            "version": LocationIdentity.version.rawValue, "apiMajor": PluginWire.apiMajor, "apiMinor": PluginWire.apiMinor,
            "platforms": [["os": "macos", "architectures": architectures, "minOS": "13.0"]],
            "permissions": LocationIdentity.permissions.map(\.rawValue).sorted(),
            "requiredHostCapabilities": LocationIdentity.requiredHostCapabilities.sorted(),
            "capabilities": LocationIdentity.capabilities, "uiRoutes": LocationIdentity.routes, "entrypoint": "service",
            "publisher": LocationIdentity.publisher, "releaseChannel": "stable", "minimumHostVersion": minimum.rawValue,
            "maximumTestedHostVersion": maximum.rawValue, "signingKeyID": keyID, "appleTeamID": team,
            "assetSHA256": digests
        ]
        if let notes = ProcessInfo.processInfo.environment["HOPWORLD_RELEASE_NOTES"] {
            manifest["releaseNotes"] = try String(contentsOfFile: notes, encoding: .utf8)
        }
        let bytes = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys, .withoutEscapingSlashes])
        guard bytes.count <= 128 * 1024 else { throw Failure("发行清单超过 Host 限制") }
        try bytes.write(to: output.appendingPathComponent("manifest.json"), options: .atomic)
        try key.signature(for: bytes).write(to: output.appendingPathComponent("manifest.ed25519"), options: .atomic)
        let publicKey = key.publicKey.rawRepresentation
        try verify(output, team: team, keyID: keyID, publicKey: publicKey)
        print(publicKey.base64EncodedString())
    }

    private static func verify(_ output: URL, team: String, keyID: String, publicKey: Data) throws {
        let manifestBytes = try Data(contentsOf: output.appendingPathComponent("manifest.json"))
        let signature = try Data(contentsOf: output.appendingPathComponent("manifest.ed25519"))
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
        guard signature.count == 64, manifestBytes.count <= 128 * 1024,
              key.isValidSignature(signature, for: manifestBytes) else { throw Failure("manifest.ed25519 签名无效") }
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: manifestBytes)
        guard manifest.schemaVersion == PluginWire.schemaVersion, manifest.apiMajor == PluginWire.apiMajor,
              manifest.id == LocationIdentity.id, manifest.version.rawValue == LocationIdentity.version.rawValue,
              manifest.appleTeamID == team, manifest.signingKeyID == keyID,
              manifest.platforms.count == 1, let platform = manifest.platforms.first,
              platform.os == "macos", platform.minOS == "13.0", !platform.architectures.isEmpty,
              Set(platform.architectures).isSubset(of: ["arm64", "x86_64"]) else { throw Failure("发行标识或平台不匹配") }
        let assets = Set(platform.architectures.map { "service-\($0)" } + ["licenses.txt", "sbom.spdx.json"])
        guard assets == Set(manifest.assetSHA256.keys) else { throw Failure("发行资产清单不完整") }
        for name in assets {
            let value = try digest(output.appendingPathComponent(name))
            guard manifest.assetSHA256[name] == value else { throw Failure("\(name) 摘要不匹配") }
        }
    }

    private static func sbom() -> [String: Any] {
        let location = "SPDXRef-HopWorld-Location"
        let sdk = "SPDXRef-HopWorld-Plugin-SDK"
        func package(_ name: String, id: String, version: String) -> [String: Any] {
            ["name": name, "SPDXID": id, "versionInfo": version, "downloadLocation": "NOASSERTION", "filesAnalyzed": false,
             "licenseConcluded": "MIT", "licenseDeclared": "MIT", "copyrightText": "Copyright (c) 2026 HopWorld contributors"]
        }
        let environment = ProcessInfo.processInfo.environment
        let sdkVersion = environment["HOPWORLD_PLUGIN_SDK_VERSION"] ?? environment["HOPWORLD_PLUGIN_SDK_REVISION"]
        return [
            "spdxVersion": "SPDX-2.3", "dataLicense": "CC0-1.0", "SPDXID": "SPDXRef-DOCUMENT",
            "name": LocationIdentity.name,
            "documentNamespace": "https://github.com/ZaoHub/HopWorld-Location/spdx/\(LocationIdentity.version.rawValue)/\(UUID())",
            "creationInfo": ["created": ISO8601DateFormatter().string(from: .now), "creators": ["Tool: HopWorld-Location Release Tool"]],
            "packages": [
                package(LocationIdentity.name, id: location, version: LocationIdentity.version.rawValue),
                package("HopWorldPluginSDK", id: sdk, version: sdkVersion ?? "API \(PluginWire.apiMajor).\(PluginWire.apiMinor)")
            ],
            "relationships": [
                ["spdxElementId": "SPDXRef-DOCUMENT", "relationshipType": "DESCRIBES", "relatedSpdxElement": location],
                ["spdxElementId": location, "relationshipType": "STATIC_LINK", "relatedSpdxElement": sdk]
            ]
        ]
    }

    private static func digest(_ file: URL) throws -> String {
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        let maximum = file.lastPathComponent.hasPrefix("service-") ? 96 * 1024 * 1024 : 4 * 1024 * 1024
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
              (1...maximum).contains(size) else { throw Failure("\(file.lastPathComponent) 不存在或大小无效") }
        return SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe))
            .map { String(format: "%02x", $0) }.joined()
    }

    private static func writeJSON(_ value: [String: Any], to file: URL) throws {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .prettyPrinted]).write(to: file, options: .atomic)
    }

    private static func directory(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: true) }
}

private struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
