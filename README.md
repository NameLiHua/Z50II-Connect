# Z50II Connect

面向尼康 **Z50II** 的 Android 原生直连工具：手机通过 Wi‑Fi 与相机建立 PTP/IP 连接，直接浏览相机里的照片和视频，并把原图稳定、可续传地保存到手机。支持 **查看并传输 / 传输锁定内容 / 即拍即传 / 视频传输**，全部在本机完成，不需要账号、云服务或第二台手机。

> 本项目与尼康（Nikon）官方无关，不是官方应用。默认只读；只有用户显式开启并确认「传完删除相机原片」后，才会在文件成功导入并校验完成后删除对应相机原片（删除不可恢复）。

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

---

## 目录

- [核心特性](#核心特性)
- [与开源项目的关系 / 参考资料](#与开源项目的关系--参考资料)
- [工程结构](#工程结构)
- [环境要求与构建](#环境要求与构建)
- [测试](#测试)
- [安装与权限](#安装与权限)
- [版本与交付物](#版本与交付物)
- [已知限制与验证状态](#已知限制与验证状态)
- [iOS 版（实验性，移植自 Android V3）](#ios-版实验性移植自-android-v3)
- [开源协议](#开源协议)

---

## 核心特性

### 1. 连接与配对（连接 Z50II）

- **两种连接拓扑**，界面只保留两个通俗入口：
  - **相机连我的手机热点（推荐）**：手机开个人热点（建议 5GHz），相机接入热点；App 先尝试上次成功 IP，再并发探测本机私有 `/24` 网段的 `15740` 端口，也支持手动输入 IP。
  - **手机连相机 Wi‑Fi（兜底）**：通过 `WifiNetworkSpecifier` 申请加入相机热点并绑定网络，自动尝试网关 / DHCP DNS 连接。
- **六步连接进度**：手机网络就绪 → 发现相机地址 → 15740 端口可达 → PTP/IP 握手 → 打开 PTP 会话 → 读取相机与存储卡；失败时显示卡在哪一步、原因和下一步动作。
- **Nikon 智能设备配对**：支持 `0x9439` / `0x952B` / `0x935A` 厂商配对流程；解决相机停在“连接向导”、退出连接界面就断连的问题。设置中可开关“连接后自动完成配对”，也支持手动“配对相机 / 重新配对”。
- **记住上次成功连接**：保存上次热点地址 / SSID / 拓扑，冷启动可自动尝试（可在设置关闭）；支持手动重连上次相机。
- **连接监督与自动重连**：断线、相机休眠时由 `ConnectionManager` 无限退避重连（1→2→4→8→15 秒），顶部横幅显示重连次数并保留队列与进度；连接与传输逻辑解耦。
- **连接医生**：检查 VPN、Wi‑Fi、本机私有地址 / 网段、当前 SSID、SnapBridge 占用、通知权限、电池优化等，并给出对应系统设置跳转；支持一键复制脱敏诊断摘要（不包含 Wi‑Fi 密码）。
- **操作步骤可折叠**：连接页默认只展示连接方式、主按钮和扫描结果，“查看操作步骤”按需展开；扫描失败时才展开详情。

### 2. 照片浏览（浏览页）

- **Room 持久索引**：连接后先取句柄列表立即出网格，后台逐项补齐 `GetObjectInfo`（进度条显示进度）；重连或重启后先展示本地缓存，不死等整卡索引。
- **两级缩略图 + 多级缓存**：
  - 网格小图优先标准 `GetThumb`，失败回退 Nikon `0x90C4` 大缩略图；
  - 全屏预览大图优先 `0x90C4`（约 1600×1200），回退 `GetThumb`；
  - 磁盘缓存位于 `cacheDir/thumbs_v2`，约 450 MB 上限 LRU 淘汰；内存中维护 512 项文件 LRU，Coil 位图内存缓存上限 25%；
  - 同一对象请求 single-flight 合并；同一连接连续失败 2 次的对象本会话跳过，避免拖垮网格。
- **筛选**：全部照片 / JPG·HEIF / NEF 原片 / 视频 / **未导入** / **已锁定**；统一通过 `MediaKinds` 做大小写无关判断。
- **按日期分组**：按拍摄时间倒序分为“今天 / 昨天 / yyyy-MM-dd / 未知日期”，右下角出现“↑ 跳到最新”按钮。
- **网格性能**：`LazyVerticalGrid` 稳定 key、按需加载；快速滚动 / 关闭页面时通过 `PtpScheduler` 与 `ThumbRepository` 取消已离屏的排队请求。
- **多选与批量下载**：长按进入多选，支持“全选当前筛选 / 取消全选”，底部吸底栏显示已选数量与“下载 (n)”；**多选模式下点击缩略图仍可进入预览**，预览右上角可勾选 / 取消，左右滑动可连续多选。
- **全屏预览**：
  - `HorizontalPager` 左右滑动切换上一张 / 下一张，顶部显示文件名、格式、大小、分辨率、拍摄时间、`n/N`；
  - 自动预取相邻 ±1 张大图；
  - 状态区与主按钮上下排列，按钮最小高度 50dp，适配系统导航栏，避免文字 / 按钮被裁切；
  - 可在预览内直接下载原图、查看传输进度 / 失败重试 / 已导入状态。
- **RAW 离线预览**：项目内置 TIFF/NEF 解析器（`NefEmbeddedJpeg`），扫描主 IFD 链与 SubIFD，提取最大内嵌 JPEG 并缓存为大图；已导入的 NEF/NRW/DNG 无相机连接也能看高清预览。

### 3. 锁定照片（锁定页）

- **锁定模式**：只识别相机保护状态；扫描时逐卡枚举句柄并重新读取对象信息校验 `protection` 字段，再由 `LockedPlanner` 规划。
- **两种导入策略**：
  - **导入之前锁定的图片 = 关（默认）**：首次对某张卡扫描时，把当前所有锁定照片的内容指纹记为基线，本次不导入；之后只有基线之外、新锁定且未导入的照片自动入队；
  - **导入之前锁定的图片 = 开**：不应用基线，所有仍处于锁定且尚未导入的照片都会入队。
- **重置基线**：带确认弹窗；只清空基线记录，不下载 / 删除任何照片，保留已导入记录；重置后下次扫描按当前开关重新建立基线。
- **锁定增量监听**：保持连接时监听对象信息变化事件（`0x4007`，350ms 去抖后复核保护位），新锁定照片自动入队；重连后若监听开启会自动补扫一次。
- **锁定页体验**：
  - 顶部收成摘要（锁定 N · 待处理 M · 已导入 K）+“扫描并传输锁定照片”主按钮；
  - 失败任务支持“重试全部失败 (n)”；
  - 基线、监听、传完删除等选项收进“锁定设置”折叠卡；
  - 列表条目可点击进入全屏预览并左右滑动，支持单条下载 / 重试。
- **传完删除相机原片**：独立开关，开启前必须弹窗确认；仅对成功导入并校验通过的文件执行删除。

### 4. 即拍即传（即拍页）

- **基线机制**：开启时把当前相机所有对象句柄写入 `LiveSeen` 作为基线，不导入旧照片；显示基线数量、本次发现数量、待传队列、最近发现记录。
- **三路发现互为兜底**：
  1. 事件通道：`0x4002` ObjectAdded、`0xC101`、`0x400D`；
  2. Nikon `0x90C7` 事件队列读取；
  3. 每 2.2 秒枚举各存储卡句柄并与 `LiveSeen` 做差集。
- **格式与类型过滤**：按“全部 / 仅 JPEG·HEIF / 仅 RAW”设置自动过滤静态照片；视频跳过并提示可在视频页手动下载；先记录 `LiveSeen` 再入队，避免重复。
- **队列优先级**：即拍即传（100）> 锁定模式（30）> 浏览下载（20），共用同一个持久队列串行传输。
- **断线恢复**：重连、相机休眠、服务恢复不重建基线；离线期间新拍的照片在重连后通过差集补传。
- **页面精简**：即拍记录默认只预览 2 条，支持“显示全部 / 收起”；已移除冗长技术原理说明，只保留操作与状态。
- **传完删除相机原片**：独立开关，开启前必须弹窗确认。

### 5. 视频（已合并到浏览页）

- 列出 `kind=VIDEO`（MOV / MP4 等）的视频对象，显示数量、合计大小、已导入数；支持 全部 / 未导入 / 已导入 筛选、全选未导入、批量 / 单条下载。
- **原文件传输**：按原始字节下载，不压缩、不转码、不改码率；保存到系统媒体库 `Movies/Z50II Connect`。
- **视频信息**：显示文件大小、分辨率与拍摄时间；已导入视频通过 `MediaMetadataRetriever` 读取时长。
- **直接播放**：已导入视频提供“播放”按钮，通过 `Intent.ACTION_VIEW` + `video/*` 调用系统播放器。
- **大文件保护**：初始 2 MiB 分块，同样走自适应分块、断点续传、空间预检、校验、SHA-256 台账、失败隔离。
- **传完删除相机原片**：独立开关，开启前必须弹窗确认。

### 6. 可靠传输引擎

- **持久任务队列**：Room 表 `transfer_tasks` 保存任务状态、已提交偏移、分块大小、重试次数、媒体 URI、删除状态等；进程重启或断线后可继续。
- **自适应分块 + 断点续传**：使用 `GetPartialObject`；照片初始 1 MiB、视频初始 2 MiB；连续 3 次成功后倍增，上限 4 MiB，失败减半，下限 64 KiB。每块写完 `fsync` 并持久化 `committedOffset` / `chunkBytes` / `attempts`；异常时把分片截断到已提交偏移再续传。
- **暂停 / 继续**：设置页、底部队列面板与完整队列子页均可暂停 / 继续；在分块边界暂停，保留已落盘偏移，继续后从断点续传，暂停状态持久化。
- **实时速度与剩余时间**：传输中显示平滑后的速度（KB/s、MB/s）与预计剩余时间；底部迷你进度条、设置页队列卡、完整任务子页同步显示。
- **失败隔离与重试**：单任务最多重试 5 次后标为 `FAILED`，不影响队列中其他任务；支持单任务重试 / 取消、重试全部失败、取消全部待传。
- **完成校验与发布**：大小 + 文件头（JPEG 还检查 EOI 结束标记）→ 流式 SHA-256 → 通过 MediaStore `IS_PENDING` 原子发布 → Room 事务内标记完成 + 写入导入台账（内容指纹）+ 更新对象已导入状态 → 删除分片；不会留下可见半截文件。
- **导入去重台账**：按内容指纹 `SHA-256(文件名|大小)`（前 32 位十六进制）+ 最终 SHA-256 记录；重复导入自动跳过，不重复保存。
- **传完删除相机原片**：
  - 浏览、锁定、视频、即拍四个页面各自独立开关，默认关闭；
  - **所有删除开关开启前必须弹窗确认是否开启**；
  - 仅当传输完成、大小 / 文件头 / SHA-256 校验通过、MediaStore 发布与台账事务全部成功后，才执行 PTP `0x100B DeleteObject`；受保护对象先 `0x1012` 清除保护再删除；
  - 失败 / 未传完不会删除；重连或进程重启后未完成的删除会按文件名 + 大小重新核对对象句柄再补删。
- **空间预检**：每块传输前检查剩余空间 ≥ 剩余待传字节 + 32 MB；流式写盘，内存占用与文件 / 总量无关。
- **后台运行**：`TransferService` 前台服务（`connectedDevice` 类型、`START_STICKY`、持续进度通知）承载连接、队列、锁定监听与即拍；`RecoveryWorker` 每 15 分钟检查未完成任务并发送恢复提醒；重开 App 或点击通知后续传。手动“强行停止”后 Android 禁止自启，需要手动重开一次。

### 7. 界面与主题

- 四个底部标签页：**即拍（首页）/ 浏览 / 锁定 / 设置**；视频已合并到浏览页，不再单独设置 Tab。
- 白色科技主题：冷白背景 + 纯白卡片 + 琥珀渐变主按钮；可在设置页切换深色主题并持久化；全屏预览固定黑底便于看片。
- 统一视觉规范：页面标题 22sp、卡片圆角 14dp、内边距 14dp、浅色强调色 `#9A5A00`。
- 设置页分组：外观 / 传输 / 连接 / 诊断 / 关于。
- 传输队列默认只展示最近 2 条任务，显示“查看全部任务（n 条）→”进入完整队列子页；诊断日志默认折叠。
- 底部迷你传输条：显示正在传输 / 已暂停 / 等待相机 / 待传数量，点击打开传输面板。

### 8. 隐私与安全

- 所有处理均在手机本机完成，不上传云端、不需要账号、不包含统计 / 广告 SDK。
- 诊断日志只记录连接与错误事件，不记录 Wi‑Fi 密码；诊断摘要自动脱敏。
- 默认只读；删除相机原片必须用户显式开启并在弹窗中确认，删除不可恢复。

---

## 与开源项目的关系 / 参考资料

本项目**没有复制任何第三方项目的源码，也没有引入第三方 PTP 实现库**。实现代码为独立编写，运行时依赖仅包括 AndroidX、Jetpack Compose、Room、WorkManager、Kotlin Coroutines、Coil 等通用开源库（许可证见各库及 `THIRD_PARTY_NOTICES.md`）。

开发过程中查阅过以下公开资料，用于核对协议事实与交互思路：

| 来源 | 查阅内容 | 本项目如何使用 |
| --- | --- | --- |
| [NikonLink](https://github.com/AchooLuv/NikonLink)（Android / Kotlin / Compose） | 公开文档 `docs/PROTOCOL.md`、`docs/USAGE.md`、`Downloader.kt` 中记录的 Z50II PTP/IP 路径与厂商扩展：双 TCP 15740 命令/数据通道与事件通道；`GetDeviceInfo`、`GetStorageIDs`、`GetObjectHandles`、`GetObjectInfo`、`GetThumb`、`GetPartialObject`；Nikon 厂商操作 `0x90C4` 大缩略图、`0x90C7` 事件队列、`0x9209` 厂商存储 ID、`0x9407/0x9408` 标记队列、`0x9439/0x952B/0x935A` 配对；`GetPartialObject` 分块续传等 | 仅作为协议线索与待复核事实，在 `ptp-core` 中独立实现 PTP/IP 客户端；未复制代码、未引入依赖、未照搬交互。查阅时该仓库未声明开源许可证。 |
| AeroShutter（MIT） | PTP/IP 连接、会话与事件处理方法论 | 仅作交叉核对，未带入代码。 |
| libgphoto2 / airnef / ptpip | ISO 15740 PTP/IP 报文、尼康厂商操作码、对象信息与事件流程 | 只核对协议事实，不将桌面库放入 APK。 |
| PixelBridge（iOS） | “本地 Wi‑Fi 发现相机、浏览缩略图、保存原图”的交互参考 | 仅交互思路参考。 |
| 尼康 Z50II 在线说明书 | 无线连接章节与规格说明 | 用于连接向导文案；固件 / 语言差异处给出兜底提示。 |

> 协议操作码、报文格式与相机行为属于互操作性事实；任何能连接 Z50II 的实现都需要遵循相同协议。本项目的连接管理、持久索引、缩略图缓存、传输队列、锁定规划、即拍发现、UI 与测试代码均为独立实现。

---

## 工程结构

```text
z50ii_connect/
├─ ptp-core/   # 自研 PTP/IP 客户端、Nikon 扩展、媒体类型、校验、锁定规划、分块策略、NEF 内嵌 JPEG 解析、模拟相机
├─ probe/      # CLI 协议探针（--demo 自检 / --host 真机探索）
├─ app/        # Android 应用：Compose UI、Room 数据库、连接 / 索引 / 缩略图 / 传输 / 即拍引擎、前台服务、WorkManager
├─ docs/       # 基线记录、版本说明、测试记录、使用与排障、优化方案
├─ deliverables/apk/  # 构建产物（APK 不纳入 Git）
├─ LICENSE
├─ THIRD_PARTY_NOTICES.md
└─ README.md
```

核心模块：

- `ptp-core`：纯 Kotlin/JVM 模块，包含 PTP/IP 握手、命令 / 数据 / 事件通道、`PtpIpClient`、`PtpProtocol`、`MediaKinds`、`MediaValidator`、`LockedPlanner`、`ChunkPolicy`、`RetryPolicy`、`NefEmbeddedJpeg`、`DemoPtpServer`。
- `app`：
  - `ptp/`：`ConnectionManager`（连接监督 / 重连）、`IndexRepository`、`ThumbRepository`、`PtpScheduler`、`ConnectionDoctor`、`WifiBinder`；
  - `transfer/`：`TransferManager`（队列 / 断点续传 / 暂停 / 锁定 / 传完删除）、`LiveCaptureEngine`、`MediaPublisher`；
  - `data/`：Room 实体与 DAO、`SettingsStore`、`ThumbCache`、`DiagnosticLog`；
  - `ui/`：`ConnectScreen`、`LibraryScreen`、`LockedScreen`、`LiveScreen`、`VideoScreen`、`SettingsScreen`、`AppRoot` 等；
  - `service/`：`TransferService`、`RecoveryWorker`、`Notifications`。

---

## 环境要求与构建

| 工具 | 版本 / 路径示例 |
| --- | --- |
| JDK | 17（例如 `C:\Users\Lenovo\.jdks\jbr-17.0.12`） |
| Android SDK | platform 35，build-tools 35.0.0 |
| Gradle | 8.9 |
| Kotlin | 2.0.21 |
| AGP | 8.7.3 |
| Compose BOM | 2024.10.01 |
| minSdk / targetSdk | 29 / 35 |

> Windows 示例路径请按本机实际 SDK / JDK 位置替换；`gradle.properties` 中可配置 `org.gradle.java.home`。

### 构建 V3（当前唯一维护版本）

```powershell
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :app:assembleDebug -Pstage=3 --console=plain
```

### 发布版（推荐，R8 精简）

```powershell
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :app:assembleRelease -Pstage=3 --console=plain
```

产物：`app/build/outputs/apk/release/app-release.apk`（约 3.4 MB，R8 + 资源压缩，当前仍使用 debug 签名）

```powershell
Copy-Item app\build\outputs\apk\release\app-release.apk deliverables\apk\z50ii-connect-1.0.0-v3-release.apk -Force
```

### Debug 版（开发调试）

```powershell
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :app:assembleDebug -Pstage=3 --console=plain
```

产物：`app/build/outputs/apk/debug/app-debug.apk`

### 版本参数说明

同一份代码支持 `-Pstage=1|2|25|3`，对应 V1 / V2 / V2.5 / V3；**当前只维护和构建 V3（`-Pstage=3`，versionCode 4 / versionName 1.0.0-v3）**，旧版本仅保留历史记录，不再同步修改。

---

## 测试

```powershell
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :ptp-core:test :probe:demoProbe --console=plain
```

当前 JVM 单元测试 22 个，全部通过：

| 测试类 | 用例数 | 覆盖内容 |
| --- | --- | --- |
| `PtpIpClientTest` | 10 | 握手、设备信息、存储 ID、对象枚举、缩略图、`GetObject`、断线续传、严格分块、GUID 校验、DeviceBusy、事件通道与 `0x90C7` |
| `PtpProtocolTest` | 3 | 响应包裁剪、`ObjectInfo` 布局、大句柄数组不截断 |
| `TransferLogicTest` | 6 | 锁定规划语义、指纹、分块策略、重试策略 |
| `NefEmbeddedJpegTest` | 3 | IFD 链取最大内嵌 JPEG、无 JPEG 返回 null、SubIFD 提取 |

内置模拟相机探针 `:probe:demoProbe` 通过：握手、枚举 120 个混合对象、保护位、150123 字节处强制断线后按偏移续传且 SHA-256 一致、`ObjectAdded` 与 `0x90C7` 队列。

更多真机验证记录见 [`docs/testing.md`](docs/testing.md)。

---

## 安装与权限

- **APK 安装**：V3 发布版（`com.z50iiconnect.app`，versionCode 4 / 1.0.0-v3，R8 精简约 3.4 MB）使用 debug 私钥签名，适合自用安装与测试；正式上架请配置自己的 release keystore。
- **权限**：附近设备 / 位置（扫描相机 Wi‑Fi 或热点模式）、通知（前台传输服务与恢复提醒）、照片 / 视频媒体库写入（Android 10+ 通过 MediaStore 发布，通常无需广泛存储权限）；热点模式可能需要系统设置中开启个人热点。
- **基本使用**：
  1. 打开 App →「连接 Z50II」选择“相机连我的手机热点”或“手机连相机 Wi‑Fi”；
  2. 按“查看操作步骤”完成相机端设置后扫描 / 加入并连接；
  3. 连接成功后进入浏览页筛选、预览、下载；或在锁定页 / 即拍页 / 视频页使用对应功能；
  4. 传输队列、暂停 / 继续、速度与剩余时间、失败重试在设置页或底部迷你传输条中查看；
  5. 如需传完删除相机原片，在对应页面打开开关并在弹窗中确认（默认关闭，删除不可恢复）。
- 遇到连接问题：设置 → 连接医生 / 复制诊断摘要，或将问题现象反馈到 Issue。详细排障见 [`docs/usage-and-troubleshooting.md`](docs/usage-and-troubleshooting.md)。

---

## 版本与交付物

当前交付 **V3 更新版（1.0.0-v3，2026-12-23）**：

- APK：`deliverables/apk/z50ii-connect-1.0.0-v3-release.apk`
- 大小：3,381,747 bytes（R8 + 资源压缩；基于 debug 私钥签名）
- SHA-256：`fe4305670dd8d7b571a0e572870e1c4d6bc2f41354f15df9458229711ffe7c1a`
- GitHub Releases：https://github.com/NameLiHua/Z50II-Connect/releases/tag/v1.0.0-v3.1
- 历史版本 V1 / V2 / V2.5 及旧版 debug APK 保留在 `deliverables/apk/` 仅作记录，不再维护。
- 版本详细变更见 [`docs/versions.md`](docs/versions.md)，设计与优化记录见 [`docs/optimization-plan.md`](docs/optimization-plan.md)。

---

## 已知限制与验证状态

- **真机验证进行中**：当前环境无手机、无 Z50II 相机、无 128 GB 存储卡；单元测试与模拟探针已通过，V3 基础连接、浏览已在用户真机验证，但部分新功能仍需真机复测：
  - 预览底部按钮 / 文字在目标机型上是否完整可见；
  - 多选预览勾选交互；
  - 暂停 / 继续断点续传、速度 / ETA 显示；
  - 浏览日期分组与“未导入 / 已锁定”筛选；
  - RAW 内嵌 JPEG 离线预览；
  - 视频时长读取与系统播放器跳转；
  - 锁定页折叠、重连自动补扫、传完删除（含受保护对象清保护后删除）。
- **协议行为依赖固件**：`0x90C4` 大缩略图、`0x90C7` 事件队列、保护位字段、配对指令在不同 Z50II 固件或存储卡状态下可能有差异；诊断日志会记录步骤与 PTP 错误。
- **RAW 预览**：使用相机 / NEF 内嵌 JPEG，不在手机端解码 RAW；未导入且缓存失效时需要重新连接相机获取缩略图。
- **视频时长**：仅已导入视频可读取时长；视频按原文件传输，不做压缩转码。
- **厂商 ROM 差异**：`WifiNetworkSpecifier`、后台前台服务、电池优化、热点设置 Intent 在不同品牌手机上表现不同，连接医生只能尽力检测与跳转。
- **后台限制**：手动“强行停止”应用后 Android 禁止自启，需要用户手动重开一次；重开后按持久偏移续传并保留监听。
- **签名**：当前发布版 APK 使用 debug 私钥签名，不适合直接上架应用商店；开源构建请使用自己的 release keystore。

---

## iOS 版（实验性，移植自 Android V3）

- 分支：`ios`（`main` 保持 Android 不动）；源码在 `ios/`（`PTPCore` + `AppCore` SwiftPM 包 + `ios/App/` SwiftUI App，最低 iOS 16，零第三方依赖）。
- 里程碑：M1 协议核心 → M2 App 骨架/连接 → M3 浏览 → M4 传输 → M5 锁定 → M6 即拍即传 → M7 收尾（队列子页/设置/诊断/未签名 IPA），代码全部完成并通过 CI（`swift test` 75/75、模拟器构建、未签名 Release archive），tag `ios-m7-final`。
- 功能对齐：连接与配对（相机连手机热点为主推）、浏览/筛选/预览/NEF 内嵌 JPEG/视频、传输队列（断点续传/校验/落盘/台账/传完删原片/暂停/速度/ETA）、锁定内容（基线/增量监听/导入旧锁定/重置基线）、即拍即传（事件队列 + 轮询 + 句柄 diff 三路发现）、设置/诊断/连接医生。
- 与 Android 的主要差异：iOS 无后台服务，传输与即拍仅在前台运行（切后台断连、回前台自动重连续传）；「手机连相机 Wi‑Fi」不做主打（需要付费开发者账号的 Hotspot Configuration 能力）；照片保存在 App 沙盒 `Documents/Z50II Connect/`（Pictures / Movies / Download），通过「文件」App → 我的 iPhone → Z50II Connect 查看，卸载 App 会一并删除。
- 未签名 IPA：GitHub Release [`ios-m7-final`](https://github.com/NameLiHua/Z50II-Connect/releases/tag/ios-m7-final) 附件 `Z50IIConnect-unsigned.ipa`（约 757 KB，`.app` 1.8 MB）+ `size-report.md`；需自签（Xcode / AltStore / Sideloadly + 免费 Apple ID）后安装到真机，详细步骤见 [`docs/ios-install-guide.md`](docs/ios-install-guide.md)。CI 也会上传 artifact `Z50IIConnect-unsigned-ipa`。
- 尚未做 iPhone 真机验证（M8 待设备）；完整实施记录见 [`docs/ios-implementation-spec.md`](docs/ios-implementation-spec.md)，方案与 61 项功能表见 [`docs/ios-migration-plan.md`](docs/ios-migration-plan.md)。

---

## 开源协议

本项目以 **MIT License** 开源，详见 [`LICENSE`](LICENSE)。

第三方库版权与许可证说明见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。欢迎提交 Issue / PR 改进 Z50II 连接、传输稳定性与界面体验。