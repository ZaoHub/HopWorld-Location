# HW-LOC-002｜HopWorld 客户端虚拟定位插件适配规范

> 版本：1.0（拟定）｜日期：2026-12-06｜依赖：HW-PLUGIN-001、HW-LOC-001
> 适用：HopWorld macOS 客户端、共享 SDK 与 Router 出口元数据的可选适配。不要求改写既有代理内核。

## 1. 接入原则

用户安装的是独立插件，但所有日常操作从 HopWorld 原生界面完成。主程序承担插件入口、事件分发、节点出口只读查询、权限确认、状态呈现；插件独立承担地理解析、调度、时区及授权测试。Router 不安装 HW-LOC，不控制 Mac 定位。Host 的网络连接、自动切换、订阅和防泄漏设置必须在插件失败时继续按原策略运行。此前 HW-4D、虚拟 IP、节点管理、自动切换等已确定架构保持不变。

## 2. 仓库对齐与实施前检查

已核查 HopWorld `main` 提交 `a89cbcb` 与 `v2.1.0` 标签。两者已有「关于 → 组件更新 → 管理更新」，管理 Xray、sing-box 与 GeoFiles，尚无独立的业务插件中心。本次在 macOS 客户端新增插件中心，以下源码为 `main` 的接入基线。

| 源码 | 实施要点 |
|---|---|
| [AppState.swift](https://github.com/ZaoHub/HopWorld/blob/a89cbcb6089a607ab4cd12476c3972ec4b47481f/HopWorld/App/AppState.swift#L9)、[ContentView.swift](https://github.com/ZaoHub/HopWorld/blob/a89cbcb6089a607ab4cd12476c3972ec4b47481f/HopWorld/Views/ContentView.swift#L20) | 在现有 `SidebarItem` 和 `NavigationSplitView` 接入「插件中心」与「虚拟定位」。可见条目同时用于侧栏列表与布局高度计算。定位入口取决于已安装状态，完成卸载后若当前停留在定位页，导航回插件中心。 |
| [AboutView.swift](https://github.com/ZaoHub/HopWorld/blob/a89cbcb6089a607ab4cd12476c3972ec4b47481f/HopWorld/Views/About/AboutView.swift#L87)、[ComponentUpdates.swift](https://github.com/ZaoHub/HopWorld/blob/a89cbcb6089a607ab4cd12476c3972ec4b47481f/HopWorld/Services/Xray/ComponentUpdates.swift#L159) | 组件更新仍负责 Xray、sing-box 和 GeoFiles。原入口、各组件自动更新开关和测速缺核心时的入口纳入回归。 |
| [GitHubFileDownloader.swift](https://github.com/ZaoHub/HopWorld/blob/a89cbcb6089a607ab4cd12476c3972ec4b47481f/HopWorld/Services/System/GitHubFileDownloader.swift#L3) | 复用通用 GitHub 下载与进度能力。插件包验证、授权、生命周期与恢复交由插件管理器。 |
| [ApplicationProxy.swift](https://github.com/ZaoHub/HopWorld/blob/a89cbcb6089a607ab4cd12476c3972ec4b47481f/HopWorld/Models/ApplicationProxy.swift#L4)、[ApplicationProxyConfig.swift](https://github.com/ZaoHub/HopWorld/blob/a89cbcb6089a607ab4cd12476c3972ec4b47481f/HopWorld/Services/ApplicationProxy/ApplicationProxyConfig.swift#L39) | 复用「仅指定应用（TUN）」已有应用选择、进程匹配和实际生效名单。已核查基线将匹配的应用汇入当前连接的同一节点出口。 |
| [ConnectionManager.swift](https://github.com/ZaoHub/HopWorld/blob/a89cbcb6089a607ab4cd12476c3972ec4b47481f/HopWorld/Services/System/ConnectionManager.swift#L723)、[出口结果处理](https://github.com/ZaoHub/HopWorld/blob/a89cbcb6089a607ab4cd12476c3972ec4b47481f/HopWorld/Services/System/ConnectionManager.swift#L864) | 桥接已生效的接管模式、连接代际和已有出口探测结果。节点探测经专用代理入口完成，属于节点出口证据；单应用是否命中仍需按应用验证。 |

实施前在目标分支核对这些路径，并检查 macOS deployment target、网络内核封装、连接状态源、出口探测、存储、签名、公证和分发。使用现有连接和出口状态源，用实际路径建立改造清单。已有事件总线、统一设置或可复用插件设施应补契约测试。ADR 记录接口、缺口、复用方案、权限、迁移和回归范围。若规范 ID 冲突，保留既有 ID 并更新编号映射。

## 3. Host 适配接口

以下 Swift 风格伪接口是语义契约，按现有语言/框架实现，不代表现有代码已存在。

```swift
protocol LocationHostBridge {
    func getConnectionSnapshot() async throws -> ConnectionSnapshot
    func getApplicationRouteSnapshot(selection: ApplicationReference) async throws -> ApplicationRouteSnapshot
    func observeEgress(scope: RouteScope, generation: UInt64) async throws -> EgressObservation
    func subscribeConnectionEvents() -> AsyncStream<ConnectionEvent>
    func getPluginPermissions(id: String) async -> PermissionSnapshot
}
protocol LocationPluginClient {
    func negotiate(_ request: Handshake) async throws -> Capabilities
    func getSnapshot() async throws -> LocationSnapshot
    func applyConfig(_ request: ConfigPatch) async throws -> OperationAccepted
    func restore(_ request: RestoreRequest) async throws -> OperationAccepted
    func stop(_ request: StopRequest) async throws -> OperationAccepted
}
```

`ConnectionSnapshot`: sessionId、generation、sequence、connectionState、routeScope、opaqueNodeId、routePolicyRevision、observedAt、supportedFamilies。`RouteScope`: `defaultTunnel`、`explicitProxyRoute`、`directByPolicy`、`unknown`；不得将应用分流路径当作全局路径。`observeEgress` 绑定当前路由，不返回订阅凭据。传入 generation 与当前不匹配立即返回 `STALE_GENERATION`；探测完成后再次检查。接口使用 HW-PLUGIN-001 的 envelope；事件、RPC 统一序列化版本。UI 订阅不可变快照，禁止 UI 直接改系统设置。

### 3.1 复用「仅指定应用」路由

- 位置同步的应用选择器使用「路由 → 按应用代理」已有应用标识。用户从已配置的应用中选择要检查或跟随的对象。在定位页的选择只保存应用引用；增删进程、切换接管模式与选择节点仍通过原有路由入口。插件通过 Host 接收不可变快照和脱敏应用标识，无需扫描进程或读取代理配置、进程绝对路径及代理凭据。
- `ApplicationRouteSnapshot` 包含应用引用、当前生效的接管模式、路由判断、出口观测引用、`sessionId`、`generation` 和 `routePolicyRevision`。Host 以连接会话实际应用的配置判断匹配，并沿用包内 Helper、单独添加的可执行路径以及原规则的例外条件。名单修改待保存、接管待生效、无法识别及按策略直连时，各自显示对应状态。
- 在该模式下，已匹配应用的目标位置来源为当前会话的实际节点出口，用同一份有效出口观测计算目标位置。把「节点出口已探测」「应用路由生效」「应用出口已验证」分别显示。只有通过该应用或受控测试进程发出符合对应匹配规则的请求并取得出口结果，才可标记其测试流量的出口已验证；测试进程的结果只归属于该测试进程。
- 应用分流决定跟随哪个网络出口。网页、原生应用的定位结果由各自适配器在授权范围内验证。系统时区是整台 Mac 的设置，需要单独授权。切换节点、切换接管方式或有效名单变化后，按当前会话重新判断；目标应用失去有效代理路由时停止跟随并恢复该任务修改过的设置或测试会话，保留只读状态。

## 4. 节点与网络事件映射

| Host 真实事件 | 插件动作 | Host 行为 |
|---|---|---|
| 开始连接 | PENDING，旧状态过期 | 不等待插件 |
| 连接建立/切换提交 | 重新获取快照、观测出口、计算目标 | 展示网络已连接 |
| 手动切换/自动故障切换 | 共用相同 generation 机制 | 保留原切换策略 |
| 相同节点出口 IP 改变 | 新观测 ID，重新计算 | 不误用节点名称 |
| 分流规则、应用名单或接管方式变化生效 | 重读生效路由快照，重新判断 scope、IPv4/IPv6；丢弃旧策略结果 | 沿用现有分流规则及应用流程 |
| 断开/连接丢失 | 停止跟随、恢复原设置 | VPN 正常断开 |
| 系统唤醒/网络切换 | 重读实际连接与出口 | 不依赖旧缓存 |
| IPC 中断/插件崩溃 | 显示降级，执行恢复检查 | 网络不受影响 |
| 退出/卸载 | 持久化恢复，检查 helper 状态 | 退出不应丢失恢复任务 |

连接与定位状态严格独立；网络已连接不代表定位成功。连续 A→B→C 切换时只允许 C 的最新结果提交，B 的超时、旧 IPC 事件不得覆盖 C；断开后晚到的 C 结果也不得重新应用。观察相同地理目标不重复写系统，必须更新观测时间和 scope。需要全局系统写入时，插件负责全局互斥与恢复租约，Host 不持有 root 权限。

## 5. 客户端导航及页面交互

- 「插件中心」：macOS 主侧栏常驻。首版显示 HopWorld-Location 的安装卡片，提供安装、启停、更新与卸载操作，显示发行版本、支持平台、权限、来源、校验、更新日志和当前状态。更新检查失败时保留本地管理操作，并按 HW-PLUGIN-001 §3.1 显示最近成功检查时间。只安装官方签名包；实验通道需明确确认。
- 「虚拟定位」：安装事务成功后在主侧栏显示，已安装但停用或需授权时仍可打开查看状态。安装未完成时在插件中心展示进度或错误。卸载过程中若恢复失败，保留入口和恢复操作；卸载成功后隐藏入口。沿用现有 HopWorld 主题及导航。
- 「定位概览」：实际出口 IP/国家/地区/城市、IPv4 与 IPv6、作用域、目标坐标及近似精度、时区、最近观测、模式开关、七项状态、恢复按钮。
- 「地图定位」：地图选点、经纬度输入、收藏；展示目标与实际出口差异；只读模式不得触发位置写入。
- 「自动同步」：跟随节点、独立手动、仅检测、停止；跟随指定应用时沿用原有应用列表，显示生效路由和目标出口证据。分项开关、断开恢复、切换验证和冲突处理。风险说明与授权按能力展示。
- 「应用兼容」：微信、QQ、Apple 地图、天气、腾讯/高德/百度地图等候选；显示平台及版本、子功能、验证证据和状态；无对应 Mac 客户端/功能则不适用。
- 「浏览器管理」：Safari、Chrome、Edge、Firefox、Brave 候选；列出已安装浏览器、适配能力、授权测试范围、启用与解除。不可给未安装浏览器显示成功。
- 「引擎管理」：L1–L6 的版本、来源、风险级别、兼容矩阵、生命周期；实验引擎默认禁用。
- 「定位记录 / 安全恢复 / 插件设置」：脱敏事件、操作结果、恢复原值、冲突说明、权限撤销、数据清除与更新策略。

主开关默认关闭；首次启用按模式展示目标及实际生效范围，逐项请求权限。系统时区变更需提示影响整台 Mac。Apple 查找行仅展示独立服务限制与检测状态，不提供定位写入开关。微信发送位置须按真实验证结果显示，不显示“保证同步”。菜单栏可选择增加非彩色状态指示，不改变既有 HopWorld H 图标四状态规范。所有文本支持本地化与辅助功能；敏感坐标默认隐藏，可经用户主动显示。

## 6. 权限流程与安装分发

1. Host 检查 manifest、平台、签名、版本、公证和依赖；展示权限清单，用户确认后安装。
2. 插件启动只读；location 权限由系统弹窗/系统设置授权，拒绝后降级，不反复骚扰。
3. 浏览器测试限用户明确选择的开发测试环境，保留浏览器权限控制及可见调试/测试标识；不得默认对所有站点生效，不伪造许可状态。
4. 时区写入通过签名辅助服务和系统支持的管理方式，参数仅允许已验证的 IANA ID；不执行任意 shell。SMAppService（macOS 13+）注册模式先做公证安装验证；受 MDM 或系统策略禁止时拒绝操作。
5. 系统级定位研究仅限批准的测试构建、隔离设备和明确兼容系统；正式版是否纳入须通过 HW-LOC-003 门禁。不可修改 TCC、关闭 SIP 或降低强化运行时。
6. 升级、关闭、权限撤销、卸载触发恢复；若恢复失败提示用户并保留恢复组件。Host 退出时不得以简单杀进程替代恢复事务。

## 7. 数据边界及安全恢复 UI

Host 配置只保存插件安装状态、入口可见性与授予的权限引用；插件保存自身设置、坐标目标与短期脱敏事件。不得把真实定位写入节点订阅、Router、遥测、崩溃报告。插件不可读取 Host Keychain 中无关凭据。Host 能主动调用 restore 并查询恢复任务；UI 明确展示 `RESTORE_PENDING`、`RESTORED`、`RECOVERY_REQUIRED`。系统状态被用户或 MDM 修改时不覆盖，说明冲突并由用户决定后续设置。不得提供清空所有 macOS 偏好设置的“修复”按钮。

## 8. Router 与 HW-4D 可选数据契约

若既有 API 可提供出口元数据，仅新增向后兼容字段；实际 API 路径由仓库审计确定：

```json
{
  "schemaVersion": 1,
  "routeId": "opaque-route-id",
  "exitId": "opaque-exit-id",
  "countryCode": "JP",
  "cityHint": "Tokyo",
  "timezoneHint": "Asia/Tokyo",
  "updatedAt": "2026-12-06T00:00:00Z",
  "source": "router-metadata"
}
```

以上为示例，不是 Router 的现存接口。通过既有身份与授权模型访问；不上传客户端真实坐标。提示数据不可直接用于系统写入，必须和客户端实际出口观测核对。旧 Router 不提供字段时，客户端独立检测，不能要求升级 Router 才能安装定位插件。HW-4D 只接收 capabilityId、status、scope、checkedAt、confidence；不将模拟位置一致性等同真实隐私保护或 AI 平台认可。

## 9. 交付任务及依赖

| 任务 | 内容 | 完成条件 |
|---|---|---|
| H-01 | 仓库审计与 ADR | 实际文件映射、权限与分发 POC |
| H-02 | Plugin SDK 与测试插件 | 版本协商、签名负例、两个测试插件的独立生命周期、无插件回归 |
| H-03 | 出口桥接及应用路由复用 | 复用 `ConnectionManager` 与应用代理模型；覆盖 IPv4/IPv6、匹配及未匹配进程、已保存与已生效规则、代际与断开测试 |
| H-04 | 原生插件中心 | 侧栏常驻、可发现官方插件；通过安装、授权、更新、离线停用和卸载、失败恢复验收 |
| H-05 | 定位 UI | 七项独立状态、作用域、目标与观测 |
| H-06 | HW-LOC 服务接入 | IPC 断开、重连、状态流、幂等恢复 |
| H-07 | 可选 Router/HW-4D 适配 | 旧版本兼容、无新增敏感数据 |
| H-08 | 集成与发布门禁 | 通过 HW-LOC-003 适用测试；安装、更新、卸载期间既有代理会话保持，卸载前读回验证系统设置已恢复 |

首发交付以「插件中心 → 安装 HopWorld-Location → 打开虚拟定位 → 停用或卸载并恢复」为端到端验收流程。插件中心随主程序发布，HopWorld-Location 以独立安装包发布。发布验收记录主程序和插件各自的构建版本。

分应用验收在 P2 出口桥接阶段完成。沿用现有 `ApplicationProxyPrivilegedTests` 的受控测试思路，在同一会话验证名单内外的进程，以及名单修改待生效、应用从代理切到直连、节点切换后的过期结果。确认插件产生的目标位置跟随有效路由，且定位管理操作不改变原名单及代理会话。微信等第三方应用按 HW-LOC-003 单独验证。

不得先合并不经审查的外部引擎代码，再补插件架构。不得把未验收的研究功能发布为稳定功能。

参考：[Apple SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice)、[Apple 后台进程管理](https://developer.apple.com/documentation/appkit/managing-ongoing-background-processes-in-your-mac)、[Apple 公证](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/)。
