# HW-PLUGIN-001｜HopWorld 通用插件架构开发规范

> 规范版本：1.0（拟定）｜日期：2026-12-06｜状态：架构基线，待仓库对齐及验收
> 适用：HopWorld 客户端；首个实现平台 macOS。本文为主程序插件基础设施规范，不改变既有网络内核和 Router 职责。

## 1. 目标与约束

采用「原生 UI 集成、独立安装包、独立进程、最小权限、可替换引擎」架构。插件缺失、停止、升级失败或卸载不得阻断正常代理连接、订阅、节点选择与 HW-4D 功能。插件中心内置，业务插件默认不安装。后续 HopWorld-Exchange 等可复用通用设施，但不得在本次顺带实现其业务。不得引入未经授权的云服务、商业账户或收费机制。MUST 表示强制，SHOULD 表示建议。本文 ID、路径、最低系统与初始版本为新提案，合并前必须核对原仓库已有契约，不覆盖既有版本编号。

## 2. 责任边界

| 组件 | MUST | 禁止 |
|---|---|---|
| Host / Plugin Manager | 注册、安装、签名校验、进程生命周期、能力协商、权限 UI | 将不可信插件代码加载到网络内核地址空间 |
| Plugin SDK | 类型契约、事件、RPC、错误模型、版本协商、UI 路由描述 | 直接暴露凭据、订阅原文、任意命令执行 |
| 插件独立服务 | 自己的业务、状态、存储、权限请求、恢复 | 修改 Host 数据库、绕开连接策略 |
| macOS 特权辅助服务 | 执行有限的经授权系统操作、恢复日志 | 通用 shell、任意文件读写、修改防盗或安全保护 |
| HopWorld-Router | 保持原有路由、出口、虚拟 IP 职责；按需提供元数据 | 执行客户端系统定位操作 |

### 2.1 macOS 插件中心与组件更新

「插件中心」是 HopWorld 主侧栏的常驻入口，负责发现、安装、授权、启停、更新、回滚与卸载业务插件。插件中心与首个业务插件 HopWorld-Location 在同一首发里程碑交付。主程序内置入口及管理能力，插件包由用户按需安装。

「关于 → 组件更新 → 管理更新」继续负责 Xray、sing-box 与 GeoFiles 的安装和更新。插件中心复用现有通用 GitHub 下载和进度能力，自行管理插件包校验、授权、进程生命周期、恢复与卸载。组件自动更新开关只作用于原有组件；业务插件有独立的安装和启用记录。现有页面和组件更新入口的回归要求见 HW-LOC-002。

```mermaid
flowchart TD
 H[HopWorld Host / 原生 UI] --> P[Plugin Manager + SDK]
 C[既有连接状态与出口检测] --> P
 P <-->|鉴权 RPC / XPC| L[独立插件服务]
 L --> E[可插拔引擎]
 L <-->|有限系统操作| A[签名特权辅助服务]
 L --> S[独立配置与恢复日志]
```

## 3. 目录与分发契约

建议逻辑结构（不是现有源码路径）：

```text
Host/Plugins/{Manager,Registry,Lifecycle,Permissions,UI,Transport}
SDK/{Manifest,Events,RPC,Errors,Compatibility,TestKit}
PluginPackage/{manifest.json,signature,service,resources,licenses,sbom}
Location/{Service,Engines,Coordinator,Recovery,Adapters,Tests}
```

每个插件具有唯一反向域名 ID；HW-LOC 建议 `com.hopworld.location`，仓库候选 `ZaoHub/HopWorld-Location`，尚未创建。插件包不可在安装后任意改写自身可执行文件。用户配置放在该插件专属 Application Support 目录；敏感密钥进 Keychain；系统辅助服务的恢复日志采用独立受限目录，所有写入原子化。分发采用签名的 GitHub Releases 资产，不允许运行远程脚本安装。特权组件只能由经过签名和公证、具有明确安装布局的受支持包安装；不能假设下载的任意 bundle 可以由主程序动态注册。原生 UI 由 Host 预置或以受限声明式路由渲染，禁止任意插件脚本、动态库进入 Host。

### 3.1 首发插件目录与离线行为

- 主程序内置官方插件清单，以稳定的插件 ID 关联展示信息、官方仓库和发行渠道。首发清单仅列 HopWorld-Location，用户打开插件中心即可发现入口。插件中心从清单指定项目的 GitHub Releases 获取候选版本，再按第 4、5、8 节核验适用平台、版本、签名和权限。GitHub 返回的发行数据只用于发现候选版本，安装以验签后的元数据为准。
- 区分本机安装记录与远端发行缓存。远端不可达时，已安装插件仍可查看、停用和发起卸载，恢复及卸载流程以本地状态为准。显示最近一次成功检查时间，并注明更新信息可能过期；从未成功检查时显示「尚未检查」。检查失败保留原有安装状态和最近已验证的发行信息，用户可手动重试。

## 4. Manifest 与版本

以下为契约示例，签名及摘要由流水线生成，不可用占位值发布：

```json
{
  "schemaVersion": 1,
  "id": "com.hopworld.location",
  "name": "HopWorld-Location",
  "version": "1.0.0",
  "apiMajor": 1,
  "apiMinor": 0,
  "platforms": [{"os": "macos", "architectures": ["arm64", "x86_64"], "minOS": "13.0"}],
  "permissions": ["network.egress.read", "connection.events.read", "location.read", "timezone.write"],
  "capabilities": ["location.status", "location.sync", "location.restore"],
  "uiRoutes": ["location.overview", "location.settings"],
  "entrypoint": "service",
  "publisher": "HopWorld",
  "releaseChannel": "stable"
}
```

`minOS` 仅为使用 SMAppService 的候选基础设施下限，不代表任何引擎已经兼容 macOS 13 或 Intel。支持矩阵须单独验证。API major 不兼容时拒绝启动；minor 新增字段须向后兼容；未知字段可忽略，未知权限必须拒绝。插件与 Host 均使用 SemVer；独立版本，不提升主程序版本代替插件版本。发布元数据含最低/最高已测试 Host 版本、每平台 SHA-256、发布签名、签名者身份、撤销信息与 SBOM；实际签名应覆盖规范化 manifest 及全部资产摘要。

## 5. 权限与安全

权限分为 `connection.events.read`、`network.egress.read`、`location.read`、`browser.test`、`timezone.write`、`location.test`、`diagnostics.export`。默认仅获得必要的只读事件权限；定位读取、浏览器测试、时区写入、实验性定位分别明确授权；拒绝/撤销不得自动重试提示。系统权限由 macOS 管理，不修改 TCC、不自动授予 Full Disk Access，不关闭 SIP、AMFI、Gatekeeper 或 Hardened Runtime。不允许任意 dylib 注入、第三方进程篡改、证书替换、设备身份伪造、隐藏模拟标识、规避应用定位权限、伪造 Find My 记录。仅支持自有设备及授权测试范围。

XPC 客户端和服务端双向校验代码签名标识及进程身份（不可仅信 PID 或自报 bundle ID）；校验用户会话及权限，root helper 仅暴露固定操作枚举和严格参数类型。RPC 禁止文件路径穿越、命令字符串及不受限 URL；限制消息大小（建议 256 KiB）、超时、并发及重放。所有状态修改必须幂等，敏感字段不写日志。签名密钥与更新密钥由官方构建系统保护，支持吊销和轮换。

## 6. Host SDK 事件协议

版本化事件 envelope：

```json
{
  "schemaVersion": 1,
  "eventId": "uuid",
  "type": "EgressObserved",
  "sessionId": "uuid",
  "generation": 42,
  "sequence": 108,
  "observedAt": "2026-12-06T00:00:00Z",
  "payload": {"routeScope": "defaultTunnel", "nodeId": "opaque-node-id", "observationId": "uuid"}
}
```

事件：`ConnectionStarting`、`ConnectionEstablished`、`ConnectionLost`、`ConnectionDisconnected`、`NodeSwitchStarting`、`NodeSwitchCommitted`、`EgressObserved`、`RoutePolicyChanged`、`NetworkChanged`、`SystemWake`、`PermissionChanged`、`HostStopping`。Host 必须提供 `getConnectionSnapshot()`，包含当前 generation、连接状态、routeScope 与观测引用。每次实际连接代际变化递增 generation；旧会话或较旧 sequence 的事件忽略；断线恢复不得被滞后网络结果覆盖。订阅后立即读取快照；IPC 断开后重连、重读快照并重算状态。Host 不能阻塞等候插件同步才完成连接。

## 7. RPC 契约

| 方法 | 请求 | 响应 |
|---|---|---|
| negotiate | apiMajor/minor, hostVersion, nonce | pluginVersion, negotiatedMinor, capabilities |
| getStatus | requestId | lifecycle, health, capabilities, activeOperation |
| start / stop | requestId, operationId | accepted 或 typed error |
| applyConfig | configRevision, patch, operationId | acceptedRevision / conflict |
| getSnapshot | requestId | immutable snapshot, revision, generatedAt |
| restore | operationId, reason | accepted, 后续状态可查询 |
| revokePermission | permissionId, operationId | status |
| prepareUpdate | targetVersion, operationId | readiness, recoveryComplete |

所有写 RPC 采用 operationId 去重；错误：`UNSUPPORTED_API`、`PERMISSION_DENIED`、`USER_APPROVAL_REQUIRED`、`INVALID_ARGUMENT`、`REVISION_CONFLICT`、`BUSY`、`TIMEOUT`、`UNSUPPORTED_PLATFORM`、`SIGNATURE_INVALID`、`RECOVERY_REQUIRED`、`INTERNAL_ERROR`。错误对象含 code、messageKey、retryable、correlationId，不含真实坐标、凭据或 shell 输出。业务操作异步返回接受状态，完成以独立状态为准。默认 RPC 3 秒超时，操作总体超时由各插件声明，不允许无限等待。

## 8. 安装、升级、卸载与崩溃

状态机：`ABSENT → DOWNLOADING → VERIFYING → INSTALLING → DISABLED → STARTING → RUNNING`；异常进入 `DEGRADED/FAILED`；停止进入 `STOPPING → DISABLED`；卸载进入 `RESTORING → UNINSTALLING → ABSENT`。签名、公证、架构或兼容性失败停在安全状态，不执行包代码。下载到暂存区，验证后原子切换版本；保留上一已知可用版本。升级前停止业务并恢复所有持久系统修改，完成数据迁移和健康检查后提交。失败回滚代码及配置；恢复失败禁止删除恢复辅助服务，清楚提示人工恢复。卸载先撤销模拟、恢复快照、确认读回、注销 helper，再删包和用户授权选择的数据。安装/升级/卸载互斥；系统重启、主程序崩溃、插件崩溃后从持久日志恢复未完成事务。无插件时 Host 不应有可见报错或网络差异。

## 9. 发布与验收

macOS 13+ 参考 SMAppService 管理经用户授权的 agent/daemon；普通用户进程采用 XPC 或受保护 IPC；签名、公证与安装布局先做 POC。每个受支持系统/架构组合至少通过安装、启动、停止、崩溃、断线、升级、回滚、卸载、权限撤销和多用户并发试验。目标（建议基线）：插件不存在时网络行为回归零差异；插件崩溃不使 Host 崩溃；无权限时不发生写操作；签名被篡改必须拒绝；恢复成功后重新读取与原设置一致。CI 采用假 Host、假引擎与签名负例；真机权限/公证另设门禁，禁止以 mock 通过替代实测。

首发验收还须覆盖以下场景：

- 在同一测试构建中使用两个不同 ID 的测试插件，验证目录、生命周期、权限与配置按插件独立管理。更新或卸载一个插件时，另一个插件保持原有运行状态。测试插件只用于验证通用性，正式发行使用官方清单。
- 模拟 GitHub 不可达，验证插件中心显示最近一次成功检查时间，已安装插件可以停用并完成本地恢复与卸载。
- 保持代理连接并持续发起连通性检查，分别安装、更新和卸载 HopWorld-Location。连接会话及选定出口在这些操作期间保持稳定，无插件动作触发的重连。卸载完成前读取并确认插件修改过的系统设置已恢复；恢复失败时保留恢复组件与状态。

## 10. 参考与开发顺序

- [Apple SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice)
- [Apple Service Management](https://developer.apple.com/documentation/ServiceManagement)
- [Apple 公证规范](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/)
- 以 HW-LOC-002 §2 的仓库核查为基线，在实施分支复核连接状态、下载和签名设施，再用测试插件验证 SDK，接入 HW-LOC 并完成同一里程碑的端到端验收。
