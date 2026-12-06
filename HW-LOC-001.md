# HW-LOC-001｜HopWorld-Location 产品与核心开发规范

> 版本：1.0（拟定）｜日期：2026-12-06｜依赖：HW-PLUGIN-001｜首发 macOS
> 中文：跃界 · 虚拟定位中心；英文：HopWorld-Location；简称 HW-LOC。原生集成式独立可选插件，默认未安装、默认关闭。

## 1. 产品目标与范围

以 HopWorld 实际选定路由的公网出口观测为目标位置源，在用户明确启用并授权后，将受支持的位置/时区测试配置跟随节点变化。七项能力全部进入规划及状态面板，不等于七项都可写入、都能同步或已通过验收。用于自有设备的定位测试、开发调试、位置隐私管理；不把虚拟坐标当真实行踪，不代替第三方服务的独立定位或防盗功能，不用于规避平台规则、伪造交易/签到证明。系统级功能存在私有接口与分发限制；需先验证后决定是否进入发行包。

| ID | 对象 | V1 目标与边界 | 门禁 |
|---|---|---|---|
| LOC-01 | 公网 IP 归属地 | 读取实际 IPv4/IPv6 出口及 GeoIP，不修改代理路由 | 稳定功能，经实测 |
| LOC-02 | 网页经纬度 | 用户授权的受控测试网页/浏览器定位测试 | 按浏览器分别验证 |
| LOC-03 | Apple 地图 | 观测当前位置；系统级模拟仅实验研究 | 未证实，不承诺 |
| LOC-04 | macOS 天气 | 观测当前位置相关天气与缓存 | 未证实，不承诺 |
| LOC-05 | 原生应用定位 | 自有测试应用的 Core Location；第三方仅兼容验证 | 按应用/版本验证 |
| LOC-06 | Apple 查找 | 保留真实防盗/查找服务，仅提示限制及手动验证 | 只读，不修改 |
| LOC-07 | 系统时区 | 经授权同步 IANA 时区并恢复原设置 | 读回验证 |

微信发送当前位置、实时位置、朋友圈、小程序，QQ 及地图应用列入 L6 的首批兼容矩阵；不得默认认定 Mac 版具备这些入口，也不得自动发送消息、改写位置消息或操作第三方账户。

## 2. 模式与冲突

`OFF`：停止并恢复；`FOLLOW_EGRESS`：跟随当前出口，默认用户选择的启用模式；`MANUAL`：自选地图点或坐标，可在未连 VPN 时用于受控测试；`VERIFY_ONLY`：只读，无系统写入。独立虚拟定位为 MANUAL 在未连接时的子场景，并非重复的模式。切换模式必须重新确认受影响能力与恢复原设置。公网 IP 行只展示实际出口，不因 MANUAL 而变更；目标位置与实际出口不一致时明确标注。每项启用开关独立，Apple 查找仅提供检查状态，不提供写入开关。多出口/分流下不得宣称全机统一，默认仅跟随指定代理路径；浏览器按实际路由标记适用范围。系统时区为全机共享，必须明确提示影响其他用户和日历显示。

## 3. 核心组件

```mermaid
flowchart TD
 A[Host 出口事件 / 快照] --> B[L5 出口观测与 GeoIP]
 B --> C[Location Resolver]
 M[自定义坐标] --> C
 C --> D[Sync Coordinator / generation]
 D --> E[L1 系统定位研究]
 D --> F[L2 自有应用测试]
 D --> G[L3 浏览器测试]
 D --> H[L4 时区]
 E --> I[L6 观测与验收]
 F --> I
 G --> I
 H --> I
 B --> I
 I --> U[Host UI / HW-4D 只读摘要]
 D --> R[恢复日志 / 权限管理]
```

六引擎使用共同适配契约，L5 不替代原有网络内核，L6 不改变系统/应用状态。L1 与 L2 分开：前者系统级实验，后者自有测试应用的官方调试/依赖注入。引擎通过注册表按平台与能力选择，默认拒绝未批准、未签名、未知系统 build 的实验引擎；禁止回退到降低安全保护的方案。

## 4. 实际出口观测与解析

L5 优先消费 Host 已有出口观测能力；若缺失，补充遵循路由策略的观测 API。探测必须明确绑定被测路由或代理传输，不允许探测失败时无提示直连。IPv4/IPv6 分别识别，区分 unavailable、blocked、not_tested、direct_by_policy、observed；HTTP CONNECT/SOCKS/TUN 按实际作用域检测，不能仅解析订阅节点域名。节点名称、服务器入口、ASN 注册国和 Router 声明元数据仅辅助，不作最终定位。采用至少两个经审查、用户知情的观测来源或现有可信服务；尽量用本地 GeoIP 数据，远程 API 仅发送必要字段。不要把真实设备坐标、账号或节点密码上传。缓存建议 15 分钟，代际变化强制失效；来源和数据库版本可追踪。

WGS84 经纬度，纬度 [-90,90]、经度 [-180,180]；精度用米，GeoIP 是近似位置，不得默认为精确 GPS。坐标缺失为 null，不使用 (0,0) 补值。IP 地理定位冲突、IPv4/IPv6 跨地区、多路径异地或无法确定时区时，状态 `AMBIGUOUS`，不自动写入依赖该位置的系统设置；提示用户选择受支持路径或改为仅检测。时区采用 IANA ID，使用系统时区数据库及独立的合法地理映射数据处理 DST；不得仅按国家或 UTC 偏移推导。跨时区国家必须有可靠城市/坐标映射，否则待确认。

## 5. 数据契约

```json
{
  "schemaVersion": 1,
  "sessionId": "uuid",
  "generation": 42,
  "observationId": "uuid",
  "routeScope": "defaultTunnel",
  "egress": [{"family": "IPv4", "address": "192.0.2.10", "status": "observed"}],
  "countryCode": "JP",
  "region": "Tokyo",
  "city": "Tokyo",
  "coordinate": {"latitude": 35.6762, "longitude": 139.6503, "accuracyMeters": 25000, "datum": "WGS84"},
  "timezoneId": "Asia/Tokyo",
  "source": "geoip-dataset-example",
  "sourceVersion": "example",
  "confidence": "approximate",
  "observedAt": "2026-12-06T00:00:00Z"
}
```

上例为文档保留地址及示例城市，不是真实探测。`LocationTarget` 含 mode、targetId、generation、coordinate、timezoneId、routeScope、source、createdAt、expiresAt；`EngineCapability` 含 engineId、engineVersion、platformBuild、supportedScopes、read/write/test flags、requiresConsent、riskLevel、validationLevel；`CapabilityResult` 含 capabilityId、targetId、generation、expected、observed（可脱敏）、evidenceType、checkedAt、status、errorCode。状态：`DISABLED`、`NOT_INSTALLED`、`PERMISSION_REQUIRED`、`PENDING`、`APPLYING`、`APPLIED_UNVERIFIED`、`VERIFIED`、`PARTIAL`、`MISMATCH`、`STALE`、`UNSUPPORTED`、`RESTRICTED`、`FAILED`、`RESTORE_PENDING`、`RESTORED`。`VERIFIED` 只能来自该功能自身独立观测证据；其他能力成功不能推导它成功。

## 6. 统一调度

1. 连接、切换提交、出口变化、网络变化、休眠唤醒或策略变化时获取 Host 快照；取消旧 generation 的异步任务。
2. FOLLOW 模式等待连接稳定后探测（建议 1.5 秒去抖，5–15 秒等待上限，具体实测调整）；保持旧状态标记为 stale，不能显示新节点同步成功。
3. 解析目标位置，校验来源、权限、兼容性与当前 session/generation；目标不明确则仅展示检测，不写入。
4. 计划变更，计算依赖及全局影响；持久化原始快照、操作 ID 和写前日志；逐项调用已授权引擎。
5. 每一步写入前后检查 generation 和权限；过期任务不得提交，必要时恢复该事务的修改；串行化全局写入。
6. L6 独立读回；区分 applied、verified、partial、unsupported；失败项单独处理，不阻塞 VPN。全局状态为 ALL_ELIGIBLE_VERIFIED / PARTIAL / FAILED / VERIFY_ONLY 等，不以不支持项计作成功。
7. 断开、停止、模式切换、撤销、卸载、崩溃或会话退出触发恢复；若暂时网络丢失，按默认立即停止跟随并恢复，不以旧位置持续冒充新出口。恢复完成后新连接可开始新会话。

建议初始参数：检测间隔 60 秒（仅在 FOLLOW 且开启时）、重试最多 2 次，指数退避；无出口/地理冲突不连续请求外部服务。超时以具体引擎实测配置为准。所有变更操作记录 correlationId；对用户实时展示进度而不伪造成功。

## 7. 持久化、异常恢复与多用户

`settings` 保存模式、能力授权、检测间隔、收藏位置、配置 revision；`operations` 保存 operationId、generation、stage、结果与时间；`restore_journal` 保存原值、原键是否存在、最后写入值、所有者 session、恢复状态。原始快照在首次修改前写入并 fsync，切换节点不得覆盖首次快照。恢复采用 compare-and-restore：如果当前值仍等于插件最后写入值则恢复原值；若用户/MDM 改动，停止覆盖并提示，保留审计。记录自动时区开关及原时区；不改变 UTC、NTP、日期时间及账号地区。已授权的浏览器会话关闭或撤销时解除其测试配置，不修改其他浏览器资料。

系统级资源须跨进程/用户互斥，仅一个会话持有可写租约；其他会话只读或提示冲突。签名辅助服务如负责恢复，可独立发现 Host/插件异常退出并在启动时重放待恢复日志；恢复失败保留 helper 与日志，提供用户可操作的恢复指引。默认不长期保存真实物理坐标；诊断日志脱敏，建议 7 天或 10 MB 上限，可一键清除；恢复日志只包含恢复必要的设置，不可在恢复前删除。导出日志必须用户明确操作并预览脱敏字段。

## 8. UI 及 Router 协作

插件未安装时插件中心提供安装详情；安装后显示虚拟定位入口。顶部显示实际出口、目标位置、作用域、近似精度、时区、观测时间、模式、恢复状态。七项卡片分开显示目标和观测、权限、兼容性、最近验证；不支持项不得假显示绿色。微信等应用的每个子功能单列，未测试版本显示未验证。地图只用于选点/展示目标，不将 IP 城市中心标成真实物理地点。

Router 保持虚拟 IP 与出口调度；可通过现有鉴权接口提供出口候选、路由 ID、国家/城市/时区提示、更新时间。字段扩展可选，不增加服务端定位插件；客户端以实际出口观测为准。HW-4D 可以消费只读一致性摘要，但不修改原评估体系、不得将定位一致性解释为账号安全或平台认可。

## 9. 发布门禁

V1 正式能力：仅在已验证组合上开放出口识别、时区同步、受控浏览器/自有应用测试；系统级定位实验性组件不默认安装或开启。Apple 地图、天气、任意第三方原生应用、微信须逐项实测；Apple 查找永久按当前规范只读提示/验证，禁止尝试篡改其服务。新增平台通过适配注册，不假设 macOS 方法可用于 iOS。验收详见 HW-LOC-003。

参考：[Core Location](https://developer.apple.com/documentation/corelocation)；[IANA tz database](https://www.iana.org/time-zones)；[Apple 查找网络](https://support.apple.com/en-us/104978)；[模拟位置标记](https://developer.apple.com/documentation/corelocation/cllocationsourceinformation/issimulatedbysoftware)。
