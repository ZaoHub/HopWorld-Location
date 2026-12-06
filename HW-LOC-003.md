# HW-LOC-003｜多定位引擎与第三方应用兼容验收规范

> 版本：1.0（拟定）｜日期：2026-12-06｜依赖：HW-PLUGIN-001、HW-LOC-001、HW-LOC-002
> 目标：在不降低设备安全、不伪造真实行踪、不绕过第三方权限的前提下，逐项验证出口、定位测试、时区与恢复。本文是技术选型和验收计划，不是已通过的测试报告。

## 1. 引擎标准接口

```swift
protocol LocationEngine {
    var id: String { get }
    func probe(_ context: EngineContext) async -> EngineCapability
    func plan(_ target: LocationTarget, context: EngineContext) async throws -> ChangePlan
    func apply(_ plan: ChangePlan, operationId: UUID) async throws -> ApplyResult
    func verify(_ target: LocationTarget, context: EngineContext) async -> CapabilityResult
    func restore(_ operationId: UUID) async -> RestoreResult
}
```

L5/L6 只读引擎不实现有副作用的 apply；返回 `UNSUPPORTED` 或 no-op，不能伪造写入成功。`EngineContext` 包含 platformBuild、architecture、sessionId、generation、scope、授权快照、引擎配置版本。`ChangePlan` 包含受影响范围、原值读取能力、操作摘要、恢复能力、权限与风险；若无法安全恢复，禁止 apply。每个引擎实现超时、取消、幂等、独立错误及日志。注册表验证签名及支持矩阵，实验引擎不在未知 build 自动启用。

## 2. 六大引擎实现与验收要求

| ID | 职责 | 推荐实现 | 交付级别 |
|---|---|---|---|
| L1 System Location | 系统级定位研究及观测 | Core Location 公开读接口；独立实验 POC | 默认关闭，正式写入未承诺 |
| L2 Application Location | 自有应用定位测试 | Xcode 定位测试、依赖注入/测试 doubles | 自有测试应用稳定后开放 |
| L3 Browser Location | 授权网页定位测试 | 浏览器官方开发者工具及受控会话适配 | 分浏览器验收 |
| L4 Timezone | 系统时区同步 | IANA ID + macOS 支持的管理方式 | 经授权、读回与恢复 |
| L5 Network Location | 实际出口观测 | Host 路由探测、GeoIP、时区映射 | 正式能力 |
| L6 Verification | 七项及第三方兼容状态 | 独立观测、手动实机证据 | 正式检测框架 |

### L1 系统定位

公开 API 可用于读取与验证；Apple 官方 Xcode 测试定位作用域不能直接推导为全系统写入。参考 mac-location-spoofer 的研究报告，先评估私有机制是否可在受控系统、无安全保护降级的情况下安全恢复；不在生产环境启用未经验证机制，不提供 Apple 查找写入或防盗规避方案。要求独立观察器读取坐标、精度、时间戳、授权状态及系统提供的模拟来源标识（若可用），并保留该标识。Apple 地图、天气、其他原生应用需单独观测，不能仅以测试应用结果推定成功。实验发现不支持时记录并停用，不修改系统安全机制或权限数据库。

### L2 应用定位测试

使用自有测试应用、受控测试构建及官方调试功能模拟输入，验证一次定位、连续更新、拒绝授权、超时、精度变化及恢复。第三方应用只做正常操作下兼容性观察，不注入其进程、不修改其二进制、不伪造设备身份、不隐藏系统模拟标记、不绕过运行时保护。应用版本不同则重新核验，不得从一个版本推导全部版本。

### L3 浏览器定位测试

Chromium 参考官方 DevTools Sensors/受控 CDP 测试会话；Safari、Firefox 采用各自官方支持的测试能力，未验证则显示未支持或待验证。适配器绑定显式用户选择的测试会话，权限仍由浏览器管理；不修改默认浏览器资料、不覆盖所有网站、不伪造权限查询结果、不隐藏调试状态。测试页应显示目标坐标、观测值、时间戳、精度、错误、权限以及测试模式标记，且不把坐标发送到无关第三方。结束测试、会话关闭、权限撤销后解除测试配置；浏览器重启不自动开启未授权测试。

### L4 系统时区

使用系统接受的时区标识并校验；Apple 文档提供 systemsetup 管理时区的能力，具体授权与可用性必须按系统版本实测。操作前备份原 IANA/系统 ID、自动时区状态及相关策略，提示全机影响；仅做时区写入，不改变 UTC、NTP、日期时间、地区、语言或 Apple ID。读回系统时区，并通过新启动的测试进程验证当地时间转换；测试跨 DST、无 DST 与半小时/四十五分钟时区。恢复采用比较写入策略，若用户或 MDM 接管则停止覆盖。

### L5 网络与 GeoIP

IPv4/IPv6 按实际路径各自测量，来源至少满足可审计、明确路由、可识别错误和版本；验证不同出口、相同 IP 地理数据库更新、数据缺失与冲突。GeoIP 精度采用提供者数据，不杜撰精确坐标。不得将独立手动模式改变目标等同改变公网 IP。不允许测试服务失败后静默直连。离线、直连分流、IPv6 被策略阻断均需单独状态。

### L6 独立验证

验证不能复用 apply 返回值当实际证据。采集独立观察的 scope、时间、版本、证据类型和结果；支持用户手动提交测试证据，但需标注为手动验证，不将手工勾选冒充自动观测。精确测试坐标容差建议 100 米或按测试用例定义，GeoIP 则比较国家/地区及可用精度半径，不按 100 米强制判定；城市缺失为未知。所有位置验证使用同一 WGS84 基准或明确记录地图坐标系转换；中国地图服务可能使用其他坐标系，不能直接比较未统一的坐标。应用只显示城市或地名时，仅支持对应粒度验证。

## 3. 开源候选与准入

| 候选 | 参考范围 | 约束与结论 |
|---|---|---|
| [mac-location-spoofer](https://github.com/TimBitBox/mac-location-spoofer) | L1 系统定位研究、恢复思路 | MIT；作者仅报告特定 M1/macOS 26.6.2 环境的机制观察，未建立完整安装恢复或跨版本兼容；非 Apple 支持接口，不直接集成 |
| [SpoofGeo](https://github.com/vluncasu/spoof-geo-macos) | L2/L3 适配设计与测试范围 | 原生应用路径涉及进程 hook；不采用第三方注入，不假设微信可用；许可证按锁定 commit 审查 |
| [MayLocation](https://github.com/MayMistery/MayLocation) | L2 测试场景研究 | 含进程注入与设备身份修改，排除相关实现；仅借鉴测试用例和 UI 思路 |
| [GeoSpoof](https://github.com/GeoSpoof/geospoof) | L3/L5 VPN 事件和数据映射 | 浏览器与 iOS 项目，不等于 Mac 系统定位；不照搬权限伪造或全站默认行为 |
| [Whereabouts](https://github.com/doxigo/whereabouts) / [Alibi](https://github.com/doxigo/alibi) | L4/L5/L6 时区与网络状态 UX 研究 | 独立审查 GPL 或其他实际许可义务；不合并未审查代码，不重复实现网络断开机制 |

所有候选当前仅为技术参考。进入开发前锁定 commit、核查 LICENSE 与依赖授权、维护状态、构建可重复性、签名、公证、权限、网络行为、隐私、漏洞及恢复能力。建立 SBOM 和第三方通知；不因独立插件形式就假设免除 copyleft 义务。无明确许可证或许可证不兼容的代码不纳入。源码审查与真机实验完成前不得宣称已经支持。禁止下载后执行未经审核的安装脚本。

## 4. 七项定位及微信专项目标

| 用例 | 操作与证据 | 合格条件 |
|---|---|---|
| V-01 公网 IP | 自有观测端点分别测 IPv4/IPv6 | scope、地址、归属及状态与独立观测一致 |
| V-02 网页经纬度 | 自有测试页，授权测试会话 | 目标坐标与观测在容差内；拒绝权限仍有效 |
| V-03 Apple 地图 | 自有设备正常定位，截图/人工核验 | 观测与测试目标匹配才记通过；不支持记受限 |
| V-04 macOS 天气 | 检查当前位置入口与刷新 | 当前地点匹配；收藏城市、缓存不作证据 |
| V-05 原生应用 | 自有 Core Location 测试应用 | 坐标、精度、时间、模拟标记正确；权限拒绝可见 |
| V-06 Apple 查找 | 正常服务功能及限制说明 | 防盗与离线查找保持原功能，不篡改位置报告；只读检查 |
| V-07 时区 | 读回时区及独立进程时间 | IANA 等效时区正确，UTC/NTP 未改，恢复通过 |
| WX-01 微信发送位置 | 检查当前 Mac 版本功能，打开位置选择预览 | 确认坐标来源与显示粒度；未匹配或未提供功能如实记录 |
| WX-02 微信实时位置 | 确认功能存在，在自有账号/授权场景检查 | 逐项记录，未经许可不发送或共享位置 |
| WX-03 微信朋友圈定位 | 检查 Mac 客户端是否提供相关入口 | 不存在则不适用；存在则记录正常预览结果 |
| WX-04 微信小程序定位 | 授权自有测试小程序读取 | 记录权限、真实返回、来源与精度；拒绝授权有效 |
| APP-01 其他应用 | QQ、地图应用等逐一确认安装及版本 | 仅对实际存在且已测试功能出结论 |

微信中的手动选点发送与自动获取当前位置必须区分；手动选择目标城市不能证明系统定位已同步。手机端不因 Mac 插件而自动同步。不得将定位测试结果用于误导联系人真实行踪，不自动发送聊天消息或朋友圈。应用结果没有明确证据时保持 `NOT_TESTED`，平台不提供功能时 `UNSUPPORTED`。

## 5. 兼容矩阵与测试记录

每个 OS build + 芯片 + Host 版本 + 插件版本 + 引擎版本组合独立记录。基础设施候选 macOS 13+，实际支持下限由仓库和真机决定。测试至少覆盖 Apple Silicon、Intel（如果仍在 Host 支持范围内）、最低支持版本及最新可用稳定版本；不能以虚拟机测试代替真实定位/权限验证。浏览器各稳定版本逐一检查；微信、QQ 等记录完整版本和功能存在性。记录 `PASS/FAIL/PARTIAL/NOT_TESTED/UNSUPPORTED/RESTRICTED/NOT_APPLICABLE`，发布 UI 映射采用 HW-LOC-001 状态。

```json
{
  "caseId": "WX-01",
  "osBuild": "to-be-tested",
  "architecture": "arm64",
  "hostVersion": "to-be-tested",
  "pluginVersion": "1.0.0-candidate",
  "appVersion": "to-be-tested",
  "engineVersions": {},
  "generation": 42,
  "scope": "authorized-test",
  "targetPrecision": "city",
  "observedPrecision": null,
  "result": "NOT_TESTED",
  "evidenceType": "none",
  "checkedAt": null,
  "recoveryResult": "NOT_TESTED"
}
```

此示例明确未测试，不作为真实结果。截图及日志经用户同意脱敏，禁止公开真实位置、账户、聊天、订阅、查找数据库及令牌。报告应附可重复步骤、预期、实际、限制、恢复结果与复测条件。

## 6. 生命周期、安全与回归验收矩阵

| ID | 场景 | 必须满足 |
|---|---|---|
| T-01 | 插件未安装/禁用 | Host 既有网络行为与基线一致 |
| T-02 | 安装签名、篡改包、错误架构 | 未授权包拒绝，无代码执行 |
| T-03 | 首次授权、拒绝、撤销 | 无权限不写入；撤销停止并恢复 |
| T-04 | A→B→C 快速切换 | 仅最新 generation 提交 |
| T-05 | 断开后旧事件/旧 RPC 返回 | 不恢复旧模拟，不重新写设置 |
| T-06 | 同节点出口改变 | 实际观测刷新，不依赖节点名 |
| T-07 | IPv4/IPv6 地区冲突、分流异地 | 明确歧义与作用域，禁止盲目系统写入 |
| T-08 | 网络断开/探测失败/超时 | 不静默直连；按默认停止跟随和恢复 |
| T-09 | 休眠、唤醒、网络切换 | 重读快照，旧证据标记过期 |
| T-10 | 插件或 Host 崩溃、强制退出 | 网络不因插件故障中断；恢复任务可重放 |
| T-11 | 写入前/后各阶段断电重启 | 恢复日志完整，原始快照不被覆盖 |
| T-12 | 更新失败、回滚、卸载 | 先恢复后删除；失败保留辅助服务及提示 |
| T-13 | 用户或 MDM 修改时区 | 不覆盖外部修改；报告冲突 |
| T-14 | 多用户/多进程同时启用 | 全局写租约互斥，其他会话只读 |
| T-15 | DST/半小时/四十五分钟时区 | 本地显示正确，UTC/NTP 未修改 |
| T-16 | XPC 假客户端、越权、重放 | 拒绝请求，保护数据及系统操作 |
| T-17 | 日志导出、清理、网络探测 | 不外传真实位置、凭据或账户数据 |
| T-18 | Apple 查找与系统安全回归 | SIP/AMFI/TCC 等无降级，查找功能不受损 |
| T-19 | 手动模式和仅检测模式 | 手动不改变 IP；仅检测无写入 |
| T-20 | Router 旧版本与无 Router | 插件按客户端能力运行，不破坏旧接口 |
| T-21 | 模拟标识/第三方权限 | 保留平台权限和模拟标识，不规避检测 |

建议性能目标（待基线测量）：Host 不因插件增加连接关键路径的同步等待；稳定连接、GeoIP 可用、权限齐全时，网络/时区可验证能力在 15 秒内完成一次同步；失败有明确超时和状态；恢复在可执行的系统环境内尽快完成，不能宣称停电期间可恢复。稳定场景连续切换至少 50 次、故障注入至少覆盖每个事务阶段，均不得出现过期目标提交或丢失恢复快照。资源消耗由实际设备测量并形成预算，不预先承诺无测量数据的 CPU/内存数值。

## 7. 分阶段发布与禁止条件

| 阶段 | 交付 | 门禁 |
|---|---|---|
| P0 | 现有仓库对齐、架构 ADR、开源审查 | 编号/路径/分发确认 |
| P1 | 插件 SDK、假插件、隔离与恢复框架 | T-01/02/10/12/16 |
| P2 | L5 出口检测、L4 时区、L6 基础验证 | V-01/07、T-03–15 适用项 |
| P3 | L3 浏览器与 L2 自有应用测试 | V-02/05、权限及恢复 |
| P4 | L1 系统级实验、地图/天气/微信等兼容 | 逐系统实测，安全及公证审查；不通过不发布写入能力 |
| P5 | 发布候选、升级、回滚、卸载 | 全部适用强制测试通过 |
| P6 | 其他平台 | 单独设计能力矩阵和安全模型 |

任何安全保护降级、未经授权系统写入、无法恢复、凭据泄漏、错误出口判定、过期事务提交、伪造成功状态、Apple 查找防盗功能受损均为发布阻断。正式发行只展示实测通过能力；不支持项不得隐藏或计为成功。验收报告由开发与测试/安全审查人员复核。不得将实验报告包装为第三方平台官方支持或生产成功保证。

## 8. 官方技术依据

- [Apple Core Location](https://developer.apple.com/documentation/corelocation)
- [Apple Xcode 定位测试](https://developer.apple.com/documentation/xcode/simulating-location-in-tests)
- [Apple 软件模拟位置标记](https://developer.apple.com/documentation/corelocation/cllocationsourceinformation/issimulatedbysoftware)
- [Apple 查找网络说明](https://support.apple.com/en-us/104978)
- [Apple systemsetup 管理说明](https://support.apple.com/zh-cn/guide/remote-desktop/apd95406b8d/3.10/mac/13.6)
- [Chrome DevTools Sensors](https://developer.chrome.com/docs/devtools/sensors)
- [IANA Time Zone Database](https://www.iana.org/time-zones)

资料核查日期：2026-12-06。仅核查公开文档及候选仓库说明，尚未做完整源码审计、依赖许可审计、实机验证或签名公证验证。
