# HopWorld-Location 开发与发行

定位服务是独立的 SwiftPM 可执行程序。通用插件 SDK 由 HopWorld 的 `Plugins` 包维护。默认按相邻目录布局查找 SDK。独立发行流水线可用 `HOPWORLD_PLUGIN_SDK_URL` 和 `HOPWORLD_PLUGIN_SDK_VERSION` 固定 SDK 仓库和精确标签，或用 `HOPWORLD_PLUGIN_SDK_PATH` 指向已锁定提交的本地 SDK 包。主程序本身无须引用本目录即可构建。

## 本地构建与验证

在本目录运行：

```sh
swift test
swift build -c release --product HopWorldLocationService
mkdir -p dist
Scripts/package.sh development dist/location-dev arm64 x86_64
```

打包脚本要求全新输出目录。开发模式构建 Release 二进制，使用 ad-hoc 代码签名和本次生成的临时清单密钥，生成 `manifest.json`、`manifest.ed25519`、每个架构的服务、`licenses.txt` 和 `sbom.spdx.json`。脚本会重新读取并校验签名与全部资产，成功后才移出暂存目录。开发包不满足正式 Host 的 Developer ID 和公证要求。

Host 集成测试从相邻 HopWorld 目录运行 `Scripts/Tests/test_plugins.sh`，使用独立定位服务测试安装、启停、授权、双栈出口冲突及旧代际。非相邻布局可传入 `HOPWORLD_LOCATION_PROJECT`。

## 正式发行预检

提供实际发行配置后运行 `Scripts/package.sh release <输出目录> <架构...>`：

| 环境变量 | 用途 |
| --- | --- |
| `HOPWORLD_PLUGIN_APPLE_TEAM` | Developer ID Team ID，与 Host 配置一致 |
| `HOPWORLD_PLUGIN_CODESIGN_IDENTITY` | 钥匙串中的 Developer ID Application 签名身份 |
| `HOPWORLD_PLUGIN_ED25519_KEY_ID` | Host 已配置信任的清单密钥 ID |
| `HOPWORLD_PLUGIN_ED25519_KEY_FILE` | 发行环境注入的原始 32 字节 Ed25519 私钥文件 |
| `HOPWORLD_PLUGIN_NOTARY_PROFILE` | notarytool 的钥匙串配置名 |
| `HOPWORLD_HOST_MIN` / `HOPWORLD_HOST_MAX_TESTED` | 实际支持与已经测试的 Host SemVer |
| `HOPWORLD_PLUGIN_SDK_URL` / `HOPWORLD_PLUGIN_SDK_VERSION` | 可选，独立 SDK Git 地址和精确 SemVer 标签 |
| `HOPWORLD_PLUGIN_SDK_PATH` / `HOPWORLD_PLUGIN_SDK_REVISION` | 可选，本地 SDK 包路径和写入 SBOM 的修订标识 |
| `HOPWORLD_RELEASE_NOTES` | 可选，UTF-8 更新说明文件 |

正式模式检查签名身份并提交公证，等待 Apple 接受后再验证两个架构中实际打包的二进制。该命令不会创建或上传 GitHub Release。发布时使用与清单版本相符的标签，并上传输出目录中的全部文件。正式稳定性仍按 HW-LOC-003 的真实系统及架构组合分别记录。独立命令行可执行文件从 Apple 获取公证票据，Host 的安装阶段需要能够完成该检查。

[Apple 公证工作流](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

## 当前能力

服务只消费 Host 已有路由观测。应用必须匹配当前生效的按应用代理规则，观测必须属于当前会话和指定应用引用。IPv4 和 IPv6 均有近期证据且地区冲突时暂停选择目标。观测有效期为 15 分钟，坐标按 WGS84 范围校验，落在范围外或缺失时只展示归属地。应用流量验证、真实 TUN 连续性和正式发行公证由独立验收覆盖。
