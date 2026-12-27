# HopWorld-Location 开发与发行

定位服务是独立的 SwiftPM 可执行程序。通用插件 SDK 由 HopWorld 的 `Plugins` 包维护。默认按相邻目录布局查找 SDK。独立发行流水线可用 `HOPWORLD_PLUGIN_SDK_URL` 和 `HOPWORLD_PLUGIN_SDK_VERSION` 固定 SDK 仓库和精确标签，或用 `HOPWORLD_PLUGIN_SDK_PATH` 指向已锁定提交的本地 SDK 包。主程序本身无须引用本目录即可构建。

2.0.0 面向跃界 macOS 3.0.0。使用配套主程序的 Plugins 包或包含同等接口的独立 SDK。已签名的发行包内静态链接 SDK，安装无需另行下载。源码构建需要提供配套 SDK，普通客户端无需构建服务。

## 本地构建与验证

在本目录运行：

```sh
swift test
swift build -c release --product HopWorldLocationService
mkdir -p dist
Scripts/package.sh development dist/location-dev arm64 x86_64
```

打包脚本要求全新输出目录。开发模式构建 Release 二进制，使用 ad-hoc 代码签名，默认生成一次性清单密钥。要复用开发签名，请同时设置 `HOPWORLD_PLUGIN_DEV_KEY_ID` 和只读密钥路径 `HOPWORLD_PLUGIN_DEV_SIGNING_KEY_FILE`。用于导出新密钥的 `HOPWORLD_PLUGIN_DEV_KEY_FILE` 不能同时设置。打包时会生成 `manifest.json`、`manifest.ed25519`、每个架构的服务、`licenses.txt` 和 `sbom.spdx.json`。脚本会重新读取并校验签名与全部资产，成功后才移出暂存目录。开发包不满足正式 Host 的 Developer ID 和公证要求。

Host 集成测试从相邻 HopWorld 目录运行 `Scripts/Tests/test_plugins.sh`，使用独立定位服务测试安装、启停、授权、双栈出口冲突及过期会话。非相邻布局可传入 `HOPWORLD_LOCATION_PROJECT`。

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
| `HOPWORLD_PLUGIN_SDK_URL` / `HOPWORLD_PLUGIN_SDK_VERSION` | SDK 锁定方式一，`https://github.com/ZaoHub/HopWorld-Plugin-SDK.git` 和配套的 SDK 精确版本。构建环境需要该私有仓库的读取权限 |
| `HOPWORLD_PLUGIN_SDK_PATH` / `HOPWORLD_PLUGIN_SDK_REVISION` | SDK 锁定方式二，干净的本地 SDK 包路径和当前 HEAD 的完整 Git 提交 SHA |
| `HOPWORLD_RELEASE_NOTES` | 可选，UTF-8 更新说明文件 |

正式打包必须选择一种 SDK 锁定方式。Git 标签在打包开始时解析一次，后续构建使用同一份 `Package.resolved`。本地方式从指定提交提取 SDK 文件，可指向 SDK 独立仓库的根目录，也可指向已提交的 `HopWorld/Plugins`。SBOM 记录所选 SDK 版本或提交 SHA。

正式模式检查签名身份并提交公证，等待 Apple 接受后再验证两个架构中实际打包的二进制。发布时在正式 Host 通过 `HOPWORLD_LOCATION_RELEASE_REPOSITORY=owner/repository` 指定的仓库创建与清单版本相符的 GitHub Release，并上传输出目录中的全部文件。当前 Host 匿名查询 Release，发行资产须对未登录的客户端可读。正式 Host 构建用同一个 Team ID 和 `HOPWORLD_PLUGIN_SIGNING_KEYS`（`key-id:base64-public-key`）信任该包，公钥和密钥 ID 可从打包输出取得。正式稳定性仍按 HW-LOC-003 的真实系统及架构组合分别记录。独立命令行可执行文件从 Apple 获取公证票据，Host 的安装阶段需要能够完成该检查。

[Apple 公证工作流](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

## 定位协议 2

- 服务要求宿主支持配置修订、一次性判断、原生面板、匿名地区观测和定位执行能力。最低宿主版本和所需能力列在签名清单里。启动还会通过握手复核。
- 服务在 settings-v2.json 中保存完整匿名跟随名单和已指定的浏览器坐标。首次使用 2.0.0 请重新选择。Mac 指定坐标和启用意图只存在内存中。
- location.routes.v2 对主节点与按应用线路共用解析器，比较 IPv4、IPv6 的国家、地区、城市和时区。观测有效期最长 15 分钟。没有近期匹配证据时暂停对应线路的定位。独立线路样本不包含 IP、应用名或路径。
- location.browser.v2 同时提供 Safari 和 Chromium 的候选位置。网页与系统模拟精度默认为 10 米，出口 IP 推断的真实误差可能更大。授权期间保留有效的网页候选位置，宿主仅在系统助手确认成功后暂停网页覆盖。
- location.fixed.v2 接收同一修订中的 fixedApps 目标清单。先验证全部选择和经纬度，再原子替换浏览器配置。Mac 目标只在文件提交成功后才更新。普通应用共享 Mac 定位，独立网页坐标可以在离线状态使用。
- location.mac.v2 返回本次会话、选中的观测、精度、有效期、主节点变更标识和地区差异。宿主负责用户确认、管理员授权、助手操作及恢复。切换定位不修改代理线路。
- location.check.v2 仅根据本机实测的相对距离、水平精度和会话判断位置是否一致。原始系统坐标不进入服务。
- ui.panels.v1 为注册的原生组件提供标题及说明。应用路径、系统权限和实际执行结果由宿主管理。
