# CipherRelay

跨平台加密代理客户端的 Flutter 图形界面。

Windows、Linux 和独立发行的 macOS 版可在仪表盘的 **本地代理 → ⋮ → 仅启动本地端口** 打开当前端口。应用可连接到 `127.0.0.1`，下次普通连接仍使用已保存的偏好。选择 **停止并恢复系统网络设置** 可关闭监听、等待 TUN 清理，并重试上次中断的恢复。

## 用量看板

从 2.5.0 起，配合原生库 0.11.0，电脑左侧栏和手机底栏都可以打开「用量」。
默认保留含今天在内的最近 30 个本地自然日。可切换 7 天和 30 天视图，点按或拖动柱状图，
也可以打开日历选择日期。「按天」展示当天各节点的上传、下载和占比，「汇总」展示整段时间的排行。
点节点查看它的每日趋势，当前连接不会改变。

用量从升级后开始累计。只统计代理节点成功转发的数据，回退时按实际承载连接的节点计入。
直连、绕过、节点探测和协议封装不计入。仅启动本地端口时不记录用量。
数据按天保存在本机，启用桌面控制器后可用 `GET /v1/usage` 或 MCP `get_traffic_usage` 只读查询。
统计口径详见[用量说明](https://github.com/acking-you/proxy-everything/blob/0.11.0/docs/traffic-usage.md)。

## 网站规则与本机控制

从 2.1.0 版配合原生库 0.7.0 起，Windows、Linux、macOS 直装版和 Android 可在「网站规则 → 路由图」创建按优先级排列的链条。
每条链最多 8 个端点，可设置单节点建连超时。把路由图设为默认后，未命中网站规则的新连接就会使用它。
指定域名、`*.example.org:443` 或包含匹配 `*media*` 可以选另一张图、固定 TCP 或 QUIC 节点，也可选择直连。
每份配置默认可保存 1024 条规则。点击「网站规则」旁的计数可以调整上限，也可用本机 `PUT /v1/rules/limit` 修改。低于已保存条数的设置会被拒绝。
「测试网址」只预览主机与端口的匹配结果，不发送流量。路径和查询参数不参与匹配。

建连失败后自动尝试下一个可用节点。全部失败时停止连接，不自动直连，也不重放已发送的请求。
「恢复原有分流」可清除默认图，继续使用原来的上游选择和自动分流。

单节点连接和路由图共用同一个 3D 星系。手机端可从首页进入星系。
鼠标在空白处移动会轻微改变视角，拖动可旋转，用滚轮或双指缩放。
点击星球拉近镜头，关闭详情回到之前的视角，点击复位回到初始视角。

从 2.4.1 起，星系打开时保持静止。操作镜头时，光点沿等宽弧线从本机经过路由图流向实际出口。
镜头停稳，光点随之停下。连接保持、流量更新和节点探测都不会自动启动动画。
首页和节点页在可见时共享每秒一次的采样，流量和路由状态仍会更新。

近 60 秒成功选路越多，光点越密。圆环表示连接仍然打开，淡线表示近期用过的出口，点线表示备选路径。
开启系统「减少动态效果」后保留静态路径和统计。

在星系底部选择路由图，点带编号的国旗即可定位对应星球和 TCP 或 QUIC 端口。
编辑路由图时点「设置优先级」可将节点移到任意顺位。
点击首页连接状态可定位当前上游或默认图的出口，点击流量行会优先定位仍有连接的节点。

配合原生库 0.10.0，TUN 捕获的系统共享 DNS 会在默认图首选节点建连失败时尝试后续可用节点。
排除应用自己发出的 DNS 仍走物理网卡。网站规则无法改变受保护的 DNS 路径。
已配置的外部上游继续优先处理此类 DNS。

在星球详情选择「单独使用」，新连接将改用该节点，原来的默认图和网站绑定都会保留。
直连和指定节点的规则继续生效。点「恢复路由图」即可还原。
选择「设为路由图首选」会把当前端点移到或插入队首，保留其余候选顺序。
已满 8 个端点的图只能调整顺序。单节点模式下，置顶到已绑定的图会同时恢复所有图，选择时有明确提示。
也可在 Agent 接入页面复制对应的 REST 和 MCP 示例。

点击路由图可查看绑定网站、超时、节点顺序和每个出口的选路次数，点击国旗可查看节点详情。
「代理配置」会将路由图和常规上游分开展示。从这里打开链条编辑器可保留未提交的服务器设置。
首次新建路由图时可直接输入中文名称。

「后台调度」展示探测结果、下次检查时间和恢复记录。原生监听器负责检查有连接或近期使用过的图，共用端点仅检查一次。
默认每 30 秒检查一次，失败后 10 秒复查，空闲 5 分钟后停止。控制密钥与代理密钥不同的节点可在调度设置中选择只检查传输层。
这种模式仅验证能否建立传输连接。

桌面端的「网站规则 → Agent 接入」和「订阅 → 本机控制 API」管理同一项服务，地址和令牌在重启后保持不变。智能体通过
`http://127.0.0.1:<PORT>/mcp` 连接其 MCP 服务器；「连接智能体」会复制下面的配置，并自动
填好端口和令牌。

```sh
# Claude Code
claude mcp add --transport http --scope user cipherrelay http://127.0.0.1:<PORT>/mcp --header "Authorization: Bearer <TOKEN>"
```

```toml
# Codex：~/.codex/config.toml
[mcp_servers.cipherrelay]
url = "http://127.0.0.1:<PORT>/mcp"
http_headers = { Authorization = "Bearer <TOKEN>" }
```

Cursor 或项目中的 `.mcp.json` 等 JSON 客户端，使用 `"type": "http"`、相同的 `url`，并在
`headers` 中加入 `Authorization` 请求头。「Agent 接入」提供节点、路由图、网站规则和探测的 REST 与 MCP 调用示例。
用 `resolve_route` 预览匹配，`get_node_health` 查看节点状态，`run_node_probe` 发起探测。
完整 REST 定义见 `GET /v1/openapi.json`，示例见[路由指南](https://github.com/acking-you/proxy-everything/blob/dev/docs/routing.md)。
请勿将令牌放进网址、日志或提示词。可在控制卡片上重新生成令牌。

## macOS 两个版本

CipherRelay（密流）是 Proxy UI 的新名称。直装版继续生成 `CipherRelay.app`，
保留系统代理、管理员 TUN helper、LAN 访问和进程旁路功能。独立的 `appstore`
构建目标生成 `CipherRelay.app`，通过沙盒内的 Packet Tunnel 扩展转发流量，
使用独立的应用 ID 和数据容器。详见 [商店版构建说明](docs/macos-app-store.md)。
商店版 1.2.16（42）已于 2026 年 9 月 14 日提交审核，尚未通过 App Review。

所有平台的显示名统一为 **CipherRelay**：Windows 程序为 `CipherRelay.exe`，
Linux 程序为 `CipherRelay`，iOS/macOS 应用包为 `CipherRelay.app`。
直装版和商店版仍使用独立应用 ID 和设置目录；需要并存时放在不同安装目录。
升级后重新建立仍指向 `proxy_ui` 的旧快捷方式。

应用 ID、Dart 内部包名、设置键、Windows 安装器 ID 和单实例/自启动标识保持不变。
交付文件统一采用 `cipherrelay-v<版本>-<构建号>-<平台>-<架构>.<扩展名>`，
Windows 安装器额外带 `-setup`。执行 `python3 scripts/release_artifact_name.py android arm64-v8a apk`
可生成对应交付文件名；其他平台参数见 [打包命名说明](README.md#application-and-package-names)。
发布流水线会构建并签名三种 ABI 的 Android APK，应用 ID 为 `com.proxyui.proxy_ui`。
发布前提高 `pubspec.yaml` 中的构建号。为已有版本补发 APK 时，从 `main` 运行
`android-hotfix.yaml`，填写发布标签和原生库版本。iOS 仍在本机构建和签名。

## 功能特性

- **TUN DNS 顺序回退与一键热切换（2.0.23+100）**：配合原生库 0.6.21，TUN 真实 DNS 留空时默认使用顺序回退链（`223.5.5.5 → 119.29.29.29 → 223.6.6.6 → 8.8.8.8 → 1.1.1.1`），并可在概览页 TUN 行或设置弹窗中一键实时切换为默认顺序回退、Cloudflare（`1.1.1.1`）、Google（`8.8.8.8`）、Quad9（`9.9.9.9`）、阿里 DNS（`223.5.5.5`）、腾讯 DNSPod（`119.29.29.29`）或自定义 IP，无需重启 TUN；macOS TUN 在切换 Wi-Fi/有线网络或 DHCP 续租时也会自动刷新路由、系统 DNS 与物理网卡出口。
- **应用代理**：macOS 直装版和 Windows 优先为 Claude 写入原生配置，为 Codex 生成启动器，无需 TUN。已安装的应用以自身图标列出，一键添加并使用当前 Proxy 本地端口；端口与直连规则均可按应用编辑，默认域名含 `oa` 时直连。详见 [应用代理说明与限制](docs/app-launchers.md)。

- **安全传输 v2（1.2.18+44）**：需先将客户端和路径上的所有中继、服务端升级到 native 0.4.32。在配置中启用后，TCP、UDP 和控制流量均使用独立的连接与方向密钥，失败不会自动降级。旧配置保留旧协议，需主动迁移；Mac App Store Packet Tunnel 暂不支持 v2。
- **连接恢复（1.2.17+43）**：配合原生库 0.4.31，Windows 在网络变化后刷新新连接的物理出口。原生句柄操作串行执行，清理在 UI 线程外完成，限制日志积压，并独立于日志检查连接状态。验证范围和限制见父仓库 `docs/network-resilience.md`。
- **节点星系图**：节点页默认以 3D 星系图展示。每个国家/地区是一颗印着国旗的恒星，按其在地球上的位置（从北极上方俯视）排布；节点作为行星环绕恒星，颜色表示最近一次测试结果（快速、一般、较慢、不可达、未测试），恒星外圈的状态环显示各状态占比，本机与当前节点之间以光弧相连。拖动旋转、滚轮或双指缩放，点击恒星或行星可查看节点 IP、出口 IP 和延迟，并在面板中连接或测试。尚未定位出口的节点聚在“未定位”星团，测试定位后会显示在所属国家。也可切换为按国家分组的列表视图。
- **主动检查更新**：点击标题栏的“检查更新”后才会联网。发布流水线会校验 APK 的签名证书、版本和 ABI，并对更新清单做 Ed25519 签名。Android 由系统安装器确认升级，macOS 校验开发者签名与公证后替换并重启应用，Windows 安装版静默安装（一次 UAC），Windows 便携版与 Linux 下载到“下载”文件夹。
- **代理控制**：概览页和侧边导航栏中的电源按钮可在任意页面一键启停代理
- **配置管理**：服务器地址、端口、会话密钥、本地端口设置
- **自动代理**：基于地理位置的路由（国内直连，国外代理）
- **SOCKS5 UDP**：在同一本地代理端口启用或停用 RFC 1928 UDP 转发
- **Windows TUN**：接管本机 TCP/UDP，并支持运行时修改进程排除列表
- **实时日志**：彩色日志查看器，支持级别过滤（TRACE/DEBUG/INFO/WARN/ERROR）
- **桌面日志文件**：按小时滚动并保留最近三天，支持从日志页直接打开所在文件夹
- **主题切换**：4 种配色主题（赛博朋克、日落、海洋、森林）
- **明暗模式**：深色/浅色外观切换
- **响应式布局**：自适应手机、平板、桌面屏幕
- **Material 3 设计**：现代 UI 与流畅动画

Windows、macOS、Linux、Android 和 iOS 共用优化后的星系图渲染器。
手机主页不预先构建星系场景。镜头跟随屏幕刷新率，静置后停止。
光点和镜头共用交互帧，静置时不再定时重绘。开启减少动态效果时用静态方向标记。
进入后台、最小化或窗口失去焦点时暂停动画。背景图、国旗和行星纹理随可见状态释放，页面销毁时清理文字布局。
原生库 0.6.5 通过独立 Rust crate `galaxy-geometry` 批量投影和裁剪轨道，
Flutter 复用球体光照与光晕纹理，并批量提交可见线段和节点。
批量测速时，等待探测结果期间不再重绘：测速中的圆环和进度都是静止的，
结果分批合并后再刷新界面，整轮测速只保存一次节点目录。原生库导出
`proxy_probe_nodes_v1` 时，探测作为共享运行时上的任务执行，不再为每个
节点占用一个阻塞的 isolate。
验证方法和测量范围见 [星系图资源验证](docs/galaxy-performance.md)。

## 支持平台

| 平台 | 状态 |
|------|------|
| Android | ✅ |
| iOS | ✅ |
| Linux | ✅ |
| macOS | ✅ |
| Windows | ✅ |
| Web | ⚠️ (仅 UI，无 FFI) |

## 构建

macOS 发布包通过 Developer ID 签名和 Apple 公证，验证通过后才上传 DMG。
维护者需要先按照 [macOS 签名配置](docs/macos-signing.md) 设置仓库的
Actions Secrets 和变量。公证同时覆盖应用、原生库及 TUN helper。

### 前置条件

- [FVM](https://fvm.app/) 4.x
- Visual Studio 2022，并安装“使用 C++ 的桌面开发”工作负载（Windows）
- 父级 `proxy-everything` 仓库指定的 Rust 工具链

项目通过 `.fvmrc` 固定使用 Flutter 3.47.8。请勿直接调用全局安装的
`flutter` 或 `dart`，统一使用 `fvm flutter` 和 `fvm dart`，确保本地与
CI 使用同一 SDK。

### 本地开发

```bash
fvm install
fvm flutter pub get
fvm flutter run -d windows
```

桌面 UI 依赖 Rust 编译生成的 `http_proxy` 原生库。Windows TUN 模式还
依赖 `wintun.dll`，父级构建脚本会同时放置两个 DLL。在 Windows 上从父级
仓库开发时，推荐从父级仓库根目录使用以下命令自动编译、放置 DLL 并启动 Flutter：

```powershell
.\scripts\windows\run-ui.ps1
```

同时构建完整 Rust 工作区和 Windows UI：

```powershell
.\scripts\windows\build.ps1 -Configuration Release
```

Windows 程序启动时会请求管理员权限，因为创建 Wintun 和修改路由需要提权。
TUN 进程排除列表可在连接前或连接中修改。原生层始终强制排除 UI 自身进程，
避免客户端的出站连接再次被 TUN 捕获而形成死循环。

## 持续集成与发布

`main` 和 `dev` 的代码变更会运行分析、格式检查、界面测试、打包测试和 Windows 构建。原生仓库另用当次编译的 DLL 联调 Flutter。
手动 Android 编译检查只构建分架构 APK，不上传未签名产物。

增加应用版本和构建号后，在 `main` 上触发 `build.yaml`，指定已发布的原生版本和匹配的应用标签。

```bash
gh workflow run build.yaml --ref main -f lib_version=0.7.0 -f create_release=true -f release_tag=v2.1.0
```

`scripts/stage_native_release.py` 核对每个原生包的清单、SHA256SUMS 和包内构建提交。
各桌面任务只下载本平台输入。发布包含经公证的通用 macOS DMG、Windows x64 安装包与便携包、Linux x64 压缩包、三份已签名的 Android APK 以及签名更新清单。
