# HopWorld-Location 开发与发行

定位服务是独立的 SwiftPM 可执行程序。通用插件 SDK 由 HopWorld 的 `Plugins` 包维护。默认按相邻目录布局查找 SDK。独立发行流水线可用 `HOPWORLD_PLUGIN_SDK_URL` 和 `HOPWORLD_PLUGIN_SDK_VERSION` 固定 SDK 仓库和精确标签，或用 `HOPWORLD_PLUGIN_SDK_PATH` 指向已锁定提交的本地 SDK 包。主程序本身无须引用本目录即可构建。

1.1.1 起，浏览器跟随节点时的模拟精度半径为 10 米，与「Mac 定位」和指定坐标一致。节点出口坐标仍是 IP 估算值。升级会保留浏览器坐标和跟随配置。

## 本地构建与验证

在本目录运行：

```sh
swift test
swift build -c release --product HopWorldLocationService
mkdir -p dist
Scripts/package.sh development dist/location-dev arm64 x86_64
```

打包脚本要求全新输出目录。开发模式构建 Release 二进制，使用 ad-hoc 代码签名，默认生成一次性清单密钥。要复用开发签名，请同时设置 `HOPWORLD_PLUGIN_DEV_KEY_ID` 和只读密钥路径 `HOPWORLD_PLUGIN_DEV_SIGNING_KEY_FILE`。用于导出新密钥的 `HOPWORLD_PLUGIN_DEV_KEY_FILE` 不能同时设置。打包时会生成 `manifest.json`、`manifest.ed25519`、每个架构的服务、`licenses.txt` 和 `sbom.spdx.json`。脚本会重新读取并校验签名与全部资产，成功后才移出暂存目录。开发包不满足正式 Host 的 Developer ID 和公证要求。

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
| `HOPWORLD_PLUGIN_SDK_URL` / `HOPWORLD_PLUGIN_SDK_VERSION` | SDK 锁定方式一，`https://github.com/ZaoHub/HopWorld-Plugin-SDK.git` 和 `1.0.0`（标签 `v1.0.0`）。构建环境需要该私有仓库的读取权限 |
| `HOPWORLD_PLUGIN_SDK_PATH` / `HOPWORLD_PLUGIN_SDK_REVISION` | SDK 锁定方式二，干净的本地 SDK 包路径和当前 HEAD 的完整 Git 提交 SHA |
| `HOPWORLD_RELEASE_NOTES` | 可选，UTF-8 更新说明文件 |

正式打包必须选择一种 SDK 锁定方式。Git 标签在打包开始时解析一次，后续构建使用同一份 `Package.resolved`。本地方式从指定提交提取 SDK 文件，可指向 SDK 独立仓库的根目录，也可指向已提交的 `HopWorld/Plugins`。SBOM 记录所选 SDK 版本或提交 SHA。

正式模式检查签名身份并提交公证，等待 Apple 接受后再验证两个架构中实际打包的二进制。发布时在正式 Host 通过 `HOPWORLD_LOCATION_RELEASE_REPOSITORY=owner/repository` 指定的仓库创建与清单版本相符的 GitHub Release，并上传输出目录中的全部文件。当前 Host 匿名查询 Release，发行资产须对未登录的客户端可读。正式 Host 构建用同一个 Team ID 和 `HOPWORLD_PLUGIN_SIGNING_KEYS`（`key-id:base64-public-key`）信任该包，公钥和密钥 ID 可从打包输出取得。正式稳定性仍按 HW-LOC-003 的真实系统及架构组合分别记录。独立命令行可执行文件从 Apple 获取公证票据，Host 的安装阶段需要能够完成该检查。

[Apple 公证工作流](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

## 当前能力

跟随节点时，服务只消费 Host 已有路由观测。应用必须匹配当前生效的按应用代理规则，观测必须属于当前会话和指定应用引用。IPv4 和 IPv6 均有近期证据且地区冲突时暂停选择目标。观测有效期为 15 分钟，坐标按 WGS84 范围校验，落在范围外或缺失时只展示归属地。应用流量验证、真实 TUN 连续性和正式发行公证由独立验收覆盖。

浏览器适配由定位服务生成 `location.browser.v1` 快照，包含支持的浏览器标识、网页定位命令和截止时间。Host 2.1.1 起支持该快照。获得「浏览器测试」授权后，Host 在用户打开定位窗口时启动隔离浏览器实例，校验已选应用的生效路由，并转发经过校验的命令。目标失效或授权结束时，Host 断开调试会话以解除坐标覆盖。接入该接口的 Host 可通过单独升级定位插件获取后续的浏览器名单和坐标策略更新。


## Mac 定位

1.0.4 通过 `location.mac.v1` 提供这项能力。构建需要含 `PluginRegionContext` 的 SDK。当前配套 SDK 位于相邻主程序的 `Plugins` 目录，早期的 SDK 1.0.0 缺少该类型。旧主程序不提供地区上下文时，插件继续提供按应用和网页定位。

- 插件从当前主节点的有效出口中选择坐标，识别地区差异，返回观测 ID、截止时间、差异列表、建议和提示类型。预览及开启时，独立线路只提供匿名应用引用和地区观测，不传应用名称、路径或独立出口 IP。
- 开启和确认差异使用 `macLocation`、`macSession`、`macSequence` 校验预览。插件只在内存中维护开启状态和已确认的地区，不改动原有应用名单。关闭、停用和恢复后清除状态。开启期间暂停向 Safari 和 Chromium 提供网页覆盖坐标。
- 原生授权界面由主程序显示。系统助手由主程序使用经过核对的出口观测或用户亲自输入并确认的坐标调用。插件没有管理员权限。

## 1.1.0 自动刷新与指定坐标

需使用配套更新的 HopWorld 主程序。原有的 1.0.4 接口继续可用。插件不包含管理员命令。

- `location.mac.refresh.v1` 表示服务在 `location.mac.v1` 计划中提供 `refreshNodeId`。主程序会核对节点和观测，系统助手在开启、恢复、节点或位置变化时刷新。相同节点的观测续期不会重复刷新。刷新会重启所有账户的偏好缓存和系统定位服务，可能短暂影响地图、天气和「查找」。成功仅表示服务进程已更换，实际坐标可在地图核对。
- `location.fixed.v1` 返回按浏览器标识保存的独立坐标。通过 `fixedApp`、`latitude`、`longitude` 设置，单独传 `fixedApp` 移除。支持 Safari 18+、Google Chrome、Microsoft Edge、Brave 和 Chromium。开启浏览器定位授权后，网页位置可独立于代理规则和节点。不会改变出口 IP。Mac 定位期间临时让位给系统定位。
- `fixedApp` 为 `mac` 时只在当前插件会话选择来源，不会自动开启 Mac 定位。主程序核对本次输入、插件预览和用户确认后才启动助手。指定坐标不随节点改变。开启期间禁止更改来源，关闭后可恢复跟随主节点。系统权限、插件进程或主程序退出时按原有机制恢复。
