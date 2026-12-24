# iOS 版迁移方案（Z50II Connect for iOS）

> 日期：2026-12-24
> 基线：Android `main` `11f11dd`（V3.1；与「第二版优化」末尾 `3a5e02e` 功能一致，仅连接页 3 行文案不同）
> 状态：**方案已确认（2026-12-24）**，进入 M1

## 1. 目标与边界

**目标**：把 Android V3.1 的全部功能迁移到 iOS，主体流程（连接 → 浏览 → 下载 / 续传 → 锁定 → 即拍）与 Android 保持一致；体积保持同一量级；UI 参照 Android，做不到的地方可用 iOS 原生方式简化。

**三条硬要求**
1. 功能与 Android 一致，并且**可验证**（每一项都有对应的验证方式，不靠“看起来对”）。
2. 没有 iOS 真机的情况下，把能提前验证的全部验证掉，剩下的收敛成一份短小的真机冒烟清单。
3. 体积不膨胀：不引入第三方依赖、不引入位图/字体资源。

**边界（不做）**
- 不重新设计协议和状态机：`ptp-core` 逐函数等价移植，参数照抄。
- 不假装能绕过 iOS 系统限制（后台长连接、应用内切 Wi-Fi 等），差异如实登记（见 §5）。
- 不改 Android 代码；iOS 代码放在同一仓库的 `ios/` 目录，开 `ios` 分支开发，不动 `main`。

---

## 2. 可行性结论（先说结论）

| 项 | 结论 |
| --- | --- |
| PTP/IP 协议与 Nikon 扩展 | **可 1:1 迁移**。核心在 `ptp-core` 的 5 个文件（约 90 KB Kotlin），全部是明确的字节/状态机逻辑；Swift 用 `Network.framework`（NWConnection）实现双 TCP 通道。 |
| 传输引擎 / 断点续传 / 校验 / 去重 / 锁定规划 / NEF 解析 | **可 1:1 迁移**。均为纯逻辑，22 条 Kotlin 单测可逐条移植为 XCTest，用同一组字节向量和断言。 |
| 界面 | **参照 Android 重做**（SwiftUI）。白色科技感、四个 Tab、筛选、多选、预览滑动都能做；视觉细节如果耗时，按 iOS 原生组件简化，不阻塞主线。 |
| 体积 | Android release 3.38 MB（R8 + 无图标库）。iOS 不引第三方库、不用位图字体，预计未签名 IPA 在**个位数 MB**（目标 < 10 MB），在 CI 里每个里程碑实测上报。 |
| 无真机开发 | 可行，但要分层验证：单测（CI macOS）→ 模拟相机端到端（CI macOS）→ iOS 模拟器 UI 烟测（CI）→ 真机 12 项冒烟单。**最终连接 Z50II 的握手/配对/网段这些无法模拟的部分，必须等真机。** |
| 最大的不可对等项 | **iOS 不允许前台服务式的后台长连接**：切后台/锁屏后连接会被系统挂起，即拍即传和传输只在 App 前台运行；回前台自动重连并按已存偏移续传。**已确认可接受**：用户实际在 Android 上也是前台使用，切后台本来就会断，回前台很快重连。 |

---

## 3. 功能总清单（逐项排查表）

一致性：✅ 等价移植 ｜ 🎨 UI 参照实现（允许 iOS 风格差异）｜ ⚠️ 平台差异（见 §5 说明）
验证方式：**U** 单测移植 ｜ **I** 模拟相机集成（CI）｜ **S** iOS 模拟器（构建/UI 烟测）｜ **D** 必须真机 ｜ **V** 代码审查

### 3.1 连接与配对（C）

| ID | 功能 | Android 依据 | iOS 方案 | 一致性 | 验证 |
| --- | --- | --- | --- | --- | --- |
| C01 | **主打**：相机连手机热点（推荐）；「手机连相机 Wi-Fi」入口保留但不主打（不做应用内自动加入，只给“去系统设置手动加入后回 App 扫描/填 IP”的引导；Android 端也未实测）。操作步骤可折叠，含 STA 步骤与连接向导文案 | `ConnectScreen.kt` | SwiftUI 同结构，文案照搬 | ✅（另一入口降级保留） | S |
| C02 | 找相机：先试上次成功 IP → 并发探测本机私有网段 15740 → 手动输入 IP | `ConnectionManager.scanHotspotHosts` | NWConnection 并发探测；**用 netmask 算地址范围**（iPhone 个人热点常是 `172.20.10.0/28`，不能写死 /24） | ✅ | U/I/S/D |
| C03 | 六步连接进度（网络就绪→发现地址→15740 可达→PTP/IP 握手→打开会话→读取相机与卡）；每步超时、失败原因、下一步 | `ConnectionManager.StepState` | 同状态机、同文案 | ✅ | U/S |
| C04 | PTP/IP：命令/数据通道 + 事件通道（15740）；`GetDeviceInfo`、`GetStorageIDs`、`GetObjectHandles`、`GetObjectInfo`、`GetThumb`、`0x90C4`、`GetPartialObject`、`0x90C7`；握手兼容项（350ms 延迟、尾部字段、固定 GUID 等） | `PtpProtocol.kt` / `PtpIpClient.kt` | 逐字节等价移植到 Swift；协议单测向量同源 | ✅ | U/I |
| C05 | Nikon 智能设备配对 `0x9439` / `0x952B` / `0x935A`；自动配对开关；手动配对 / 重新配对 | `ConnectionManager.runPairing` | 同操作码序列 | ✅ | U/I/D |
| C06 | 记住上次成功连接（topology/host/port/ssid）；冷启动自动尝试（可关）；重连上次相机 | `SettingsStore.kt` | UserDefaults，字段同名 | ✅ | S |
| C07 | 断线自动重连：不限次数，退避 1→2→4→8→15s；横幅显示第 n 次；队列与进度保留，恢复后续跑 | `ConnectionManager.backoff` | 同 | ✅ | U/I/S |
| C08 | 连接医生 + 一键复制脱敏诊断摘要 | `ConnectionDoctor.kt` / `DiagnosticLog.kt` | iOS 可查项：本地网络权限、Wi-Fi 开关、飞行模式、私有 IPv4、当前 SSID（需定位权限才可读）、低电量模式；跳系统设置；摘要文本格式不变 | ⚠️ 检查项按 iOS 能力调整 | V/D |
| C09 | 诊断日志（只记连接与错误，不记密码） | `DiagnosticLog.kt` | 同格式 | ✅ | U |
| C10 | 手动断开连接 | `ConnectionManager.disconnect` | 同 | ✅ | S |

### 3.2 浏览（B）

| ID | 功能 | Android 依据 | iOS 方案 | 一致性 | 验证 |
| --- | --- | --- | --- | --- | --- |
| B01 | 持久索引：先取句柄落库立即出网格，后台逐项 `GetObjectInfo` 补齐并显示进度；重连/重启先显示缓存 | `IndexRepository.kt` | SQLite 同表结构，同补齐流程 | ✅ | U/I/S |
| B02 | 两级缩略图：小图 `GetThumb`→`0x90C4`，大图 `0x90C4`→`GetThumb`；磁盘约 450 MB LRU；内存 512 项 LRU；single-flight；同一连接连续失败 2 次本会话跳过 | `ThumbRepository.kt` / `ThumbCache.kt` | 同策略；文件缓存 `Caches/thumbs_v2`，内存用自建 LRU | ✅ | U/I |
| B03 | 网格浏览：按需加载、离屏取消、稳定 key | `LibraryScreen.kt` | SwiftUI `LazyVGrid` + Task 取消 | ✅ | S |
| B04 | 单排横向筛选 8 项：全部 / RAW / JPEG / 视频 / 已导入 / 未导入 / 已锁定 / 未锁定；组内 OR、组间 AND，点“全部”清空其他 | `LibraryScreen.kt` | 同规则 | ✅ | U/S |
| B05 | 按日期分组（今天 / 昨天 / yyyy-MM-dd / 未知日期，拍摄时间倒序）+ 右下「↑ 最新」 | `LibraryScreen.kt` | 同 | ✅ | U/S |
| B06 | 选择圈常显；全选 / 取消全选；底部吸底操作栏「下载 (n)」 | `LibraryScreen.kt` | 同 | ✅ | S |
| B07 | 全屏预览：左右滑 `n/N`、文件名/格式/大小/分辨率/时间、状态与按钮（下载 / 下载并删除 / 重试 / 播放）、预览内勾选多选、±1 预取 | `PhotoPreviewOverlay` | SwiftUI 分页 + 同预取逻辑 | ✅ | S |
| B08 | RAW 离线预览：TIFF 主 IFD + SubIFD 找最大内嵌 JPEG，写入大图缓存 | `NefEmbeddedJpeg.kt` | 逐行移植，同一 fixture | ✅ | U/I |
| B09 | 视频：封面、角标、分辨率、时长（已导入后读）、已导入「播放」调系统播放器 | `VideoSupport.kt` | `AVURLAsset` 取时长；`AVPlayer` / `QuickLook` 播放 | ✅ | S/D |
| B10 | 已导入状态显示 + 内容指纹去重（不重复保存） | `import_ledger` | 同指纹算法 | ✅ | U |
| B11 | 浏览页「传完删除相机原片」开关（开启前弹窗确认） | `LibraryScreen.kt` | 同（iOS 确认弹窗） | ✅ | S/D |

### 3.3 锁定（L）

| ID | 功能 | Android 依据 | iOS 方案 | 一致性 | 验证 |
| --- | --- | --- | --- | --- | --- |
| L01 | 锁定扫描 + `LockedPlanner` 规划：逐卡保护位校验、纳入锁定视频、受格式与已导入去重约束 | `TransferLogic.kt` | 移植 | ✅ | U/I |
| L02 | 基线语义：「导入之前锁定的图片」关（首次扫描记为基线、本次不传）/ 开（全部未导入锁定项入队）；「重置基线」带确认、只清基线不动台账 | `locked_baseline` / `locked_card_state` | 同表同逻辑 | ✅ | U/S |
| L03 | 锁定增量监听：`0x4007` 事件 350ms 去抖复核；重连开启监听时自动补扫 | `ConnectionManager` | 同 | ✅ | U/I/D |
| L04 | 锁定页实时刷新：可见时 1.5s / 仅监听时 3.5s；新句柄增量入库；每轮轮转复核 12 个已有对象；传输/全扫时跳过 | `pollLockedChanges` | 同参数（仅前台运行） | ✅ | U/I/S |
| L05 | 下载免全盘扫描：基线已建→用缓存规划；仅首扫 / 重连 / 重置后完整核对；最多 32 条「未锁」复核后入队 | `LockedScreen` | 同策略 | ✅ | U/I |
| L06 | 手动「刷新锁定」：全量重读保护位、显示 n/N 进度、只更新状态不自动下载 | `MainViewModel.refreshLocked` | 同 | ✅ | U/S |
| L07 | 新对象观察名单自动同步保护位：每批 16 条、10 分钟 TTL；状态刷新与自动入队解耦 | `MainViewModel` | 同 | ✅ | U/I |
| L08 | 失败任务「重试全部失败 (n)」、单条重试 / 下载 | `LockedScreen.kt` | 同 | ✅ | S |
| L09 | 锁定页 UI：hero 摘要 + 渐变主按钮 + 「锁定设置」折叠卡 + `i` 说明 + 条目点击预览左右滑 | `LockedScreen.kt` | SwiftUI 参照实现 | 🎨 | S |
| L10 | 锁定页「传完删除相机原片」开关 | `LockedScreen.kt` | 同 | ✅ | S/D |

### 3.4 即拍即传（P）

| ID | 功能 | Android 依据 | iOS 方案 | 一致性 | 验证 |
| --- | --- | --- | --- | --- | --- |
| P01 | 开启时把当前全部句柄写入 `LiveSeen` 作基线（不导入旧照片）；显示基线数、发现数、待传队列、最近发现 | `LiveCaptureEngine.kt` | 同 | ✅ | U/I/S |
| P02 | 三路发现互为兜底：① 事件 `0x4002` / `0xC101` / `0x400D`；② `0x90C7` 队列；③ 每 2.2s 枚举句柄与 `LiveSeen` 差集 | `LiveCaptureEngine.kt` | 同三路 | ✅ | U/I/D |
| P03 | 格式过滤（全部 / 仅 JPEG·HEIF / 仅 RAW）；照片与视频均自动传（最新行为） | `TransferFormat` | 同 | ✅ | U/S |
| P04 | 优先级：LIVE 100 > LOCKED 30 > BROWSE 20，共用同一个持久队列串行 | `TransferManager.kt` | 同 | ✅ | U |
| P05 | 重连不重建基线；离线期间新拍的重连后按差集补传；恢复时 `resumeIfEnabled` | `LiveCaptureEngine.kt` | 同（仅前台重连） | ✅ | U/I |
| P06 | 即拍记录默认 2 条 +「显示全部 / 收起」、统计、最近发现文件名 | `LiveScreen.kt` | 同 | 🎨 | S |
| P07 | 即拍「传完删除相机原片」；`DeviceBusy` 删除重试（0.5/1/1.5s → 3s × 5 轮）+ 补删 | `TransferManager.kt` | 同 | ✅ | U/I |
| P08 | 后台持续监听 / 传输（前台服务 `START_STICKY` + 通知 + 进程回收自启） | `TransferService.kt` | **iOS 无对等能力**：只在前台运行；开启即拍时置 `isIdleTimerDisabled=true` 保持屏幕常亮；回前台自动重连续传 | ⚠️ 平台差异 | S/D |

### 3.5 传输引擎（T）

| ID | 功能 | Android 依据 | iOS 方案 | 一致性 | 验证 |
| --- | --- | --- | --- | --- | --- |
| T01 | 持久任务队列 `transfer_tasks`（状态 / 偏移 / 分块 / 重试 / 删除状态 / 优先级 / 模式）+ 状态机 QUEUED·PARTIAL·WAITING_RETRY·VERIFYING·FAILED·COMPLETED·CANCELLED | `Entities.kt` / `TransferManager.kt` | SQLite 同表同状态机 | ✅ | U/I |
| T02 | 自适应分块：照片初始 1 MiB、视频 2 MiB；连续 3 次成功 ×2 至 4 MiB；失败 ÷2 至 64 KiB | `TransferLogic.kt` | 同参数 | ✅ | U/I |
| T03 | 断点续传：每块 fsync + 持久化 `committedOffset` / `chunkBytes` / `attempts`；异常截断到已提交偏移再续 | `TransferManager.kt` | `FileHandle.synchronize` + 同 | ✅ | U/I |
| T04 | 完成校验：大小 + 文件头（JPEG 还查 EOI）+ 流式 SHA-256 | `TransferLogic.kt` | CryptoKit 流式 SHA256 | ✅ | U/I |
| T05 | 原子发布：MediaStore `IS_PENDING`，不留可见半截文件 | `MediaPublisher.kt` | 写 `.part` → 校验 → 原子移动到 `Documents/Z50II Connect`（§5.4）；失败/中断不留可见半截 | ✅ | U/I/S |
| T06 | 导入台账去重：`SHA-256(文件名+大小)` 前 32 位指纹 + 最终 sha256 | `import_ledger` | 同算法 | ✅ | U |
| T07 | 失败隔离：单任务最多 5 次 → FAILED，队列继续；单任务重试 / 取消、重试全部失败、取消全部待传 | `TransferManager.kt` | 同 | ✅ | U/S |
| T08 | 队列暂停 / 继续：`queuePaused` 持久化，在分块边界暂停，保留已落盘偏移 | `TransferManager.kt` | 同 | ✅ | U/S |
| T09 | 实时速度（平滑）与剩余时间估计 | `TransferManager.kt` | 同 | ✅ | U/S |
| T10 | 空间预检：剩余空间 ≥ 剩余字节 + 32 MB | `TransferManager.kt` | 同（读卷可用容量） | ✅ | U |
| T11 | 传完删除：校验 + 发布 + 台账事务全部成功后才发 `0x100B`；受保护对象先 `0x1012`；未完成删除按文件名 + 大小重新核对句柄补删 | `TransferManager.kt` | 同 | ✅ | U/I/D |
| T12 | 后台前台服务 + 进度通知 + WorkManager 恢复提醒 | `TransferService.kt` / `RecoveryWorker.kt` | iOS 不做伪后台；回前台自动恢复（偏移/队列都在 SQLite） | ⚠️ 平台差异 | — |
| T13 | 调度优先级：传输块 0 → 可见缩略图 1 → 预览 2 → 索引 3 → 保护位 4；块间让路给缩略图 | `PtpScheduler.kt` | Swift actor 同优先级 | ✅ | U/I |

### 3.6 设置与界面（S）

| ID | 功能 | Android 依据 | iOS 方案 | 一致性 | 验证 |
| --- | --- | --- | --- | --- | --- |
| S01 | 底部 4 Tab：即拍（首页、默认选中）/ 浏览 / 锁定 / 设置 | `AppRoot.kt` | SwiftUI `TabView` | ✅ | S |
| S02 | 主题：白色默认 / 深色，切换后持久化 | `Theme.kt` | SwiftUI 色板 + `preferredColorScheme` | 🎨 | S |
| S03 | 传输格式设置：全部 / 仅 JPEG·HEIF / 仅 RAW | `SettingsScreen.kt` | 同 | ✅ | S |
| S04 | 传输队列卡（默认 2 条）+「查看全部任务」子页 | `SettingsScreen.kt` | 同 | 🎨 | S |
| S05 | 设置分组：外观 / 传输 / 连接 / 诊断 / 关于 | `SettingsScreen.kt` | 同 | 🎨 | S |
| S06 | 底部迷你传输条（传输中 / 已暂停 / 等待相机 / 待传数）+ 队列面板 | `AppRoot.kt` | 同 | 🎨 | S |
| S07 | 连接相关开关：自动重连、自动配对、导入前锁定、锁定增量监听、诊断日志、队列暂停 | `SettingsStore.kt` | 同字段 | ✅ | S |
| S08 | 关于 / 隐私文案（本机处理、无账号无云） | `SettingsScreen.kt` | 同 | ✅ | S |
| S09 | 白色科技感视觉：冷白底 `#F6F7F9`、白卡 20dp、琥珀渐变主按钮、圆环 hero、状态胶囊、底部胶囊选中态 | `Theme.kt` / `Components.kt` | SwiftUI 渐变 + SF Symbols，无位图无字体 | 🎨 | S |

---

## 4. 怎么保证「迁移后和 Android 一致」

三层保障，逐层收紧：

### 4.1 代码层：逐函数等价移植
- `ptp-core` 5 个文件（`PtpProtocol` / `PtpIpClient` / `TransferLogic` / `NefEmbeddedJpeg` / `DemoPtpServer`）→ Swift 包 `PTPCore`，**函数、常量、超时、阈值全部照抄**，不“顺手优化”。
- 关键常量必须一致（清单在代码里集中成 `PtpConstants`，一眼可对比）：操作码 `0x9439/0x952B/0x935A/0x90C4/0x90C7/0x9209/0x9407/0x9408/0x100B/0x1012`；重连退避 `1/2/4/8/15s`；分块 `1MiB(照)/2MiB(视频)` 起、`×2`、上限 `4MiB`、下限 `64KiB`、连续 3 次成功才增；重试上限 5；空间余量 32 MB；缩略图磁盘 450 MB / 内存 512 项 / 连续失败 2 次跳过；锁定轮询 1.5s / 3.5s / 轮转 12 / 批量 16 / TTL 10min；即拍轮询 2.2s；事件去抖 350ms。
- 数据层 7 张表同名同字段：`cameras`、`camera_objects`、`locked_baseline`、`locked_card_state`、`import_ledger`、`transfer_tasks`、`live_seen`（SQLite 直接建，不自造 ORM）。

### 4.2 测试层：同一套测试向量
- **22 条 Kotlin 单测逐条移植为 XCTest**（同输入、同断言、同十六进制 fixture）：
  - `PtpProtocolTest` 3 条：ObjectInfo 跳过 ImageBitDepth、配对码解析、句柄数组不截断 4096
  - `PtpIpClientTest` 10 条：握手/枚举/缩略图、删除前清保护、配对注册、强制断线后偏移续传、严格分块上限、Init 被拒重试、Init 失败可重试、DeviceBusy 可恢复、事件与厂商队列、事件通道断开通知
  - `TransferLogicTest` 6 条：类型与筛选、指纹忽略句柄、锁定规划与基线、分块策略、重试策略、校验器
  - `NefEmbeddedJpegTest` 3 条：跨 IFD 链找最大 JPEG、无内嵌返回空、SubIFD 提取
- **模拟相机端到端**（Swift 版 `DemoPtpServer` 跑在 127.0.0.1 随机端口，`swift test` 内启动），期望值与 `docs/baseline.md` §3 的模拟探针逐项一致：
  - 握手：`NIKON Z 50II` / `C 1.11` / `DEMO00000001` / 连接号 1
  - 存储：SD `0x00010001`「Z50II-128G」128 GiB，`0xFFFFFFFF` SDRAM 被过滤
  - 120 个对象（JPG/NEF/HEIF/MOV/MP4）；保护位 `handle % 17 == 0` 共 7 个
  - 故障注入下载 handle 51：写至 150123 字节断线 → 按 offset 150123 续传 → 终文件 SHA-256 与源一致、attempts=2
  - 模拟新拍 handle 121 → 事件通道 `ObjectAdded [121]`、`0x90C7` 队列 1 条 → 即拍差集发现并入队

### 4.3 行为层：功能表 + 验收清单
- 本文件 §3 的每一行就是一条验收项，开发时更新其状态：`未开始 → 已实现 → 单测通过 → 模拟端到端通过 → 模拟器通过 → 待真机 / 真机通过`。**没有验证证据的不算完成**。
- 真机清单直接由 `docs/testing.md` 第 3 节（A–G）裁剪为 iOS 版（约 12 条，见 §6.3），期望值不变。

---

## 5. iOS 平台差异（如实登记，需要你接受）

| # | 差异 | Android | iOS 现实 | 我们的做法 |
| --- | --- | --- | --- | --- |
| 5.1 | **后台运行** | 前台服务持续持有连接，锁屏/切后台继续传输、即拍监听，进程被杀 `START_STICKY` 自启 | 切后台或锁屏后 socket 很快被挂起，不允许常驻服务；没有“保活”白名单 | 只在前台运行；开启即拍时屏幕常亮；所有状态已持久化，回前台自动重连 → 按 `committedOffset` 续传 → 即拍差集补传。**「锁屏挂机 30 分钟传完」这一项 iOS 做不到**，其余流程一致。**已确认接受**：Android 实际也是前台用、切后台即断、回前台很快重连，影响很小 |
| 5.2 | **应用内加入相机 Wi-Fi** | `WifiNetworkSpecifier` 申请加入并绑定进程到该网络 | `NEHotspotConfigurationManager` 需要 Hotspot Configuration entitlement；没有付费开发者账号时依赖不了它 | **已确认：只以「相机连手机热点」为主打并负责跑通**；「手机连相机 Wi-Fi」入口保留但非主打——不调用 `NEHotspotConfiguration`，只给“去系统设置手动加入相机 Wi-Fi → 回 App 扫描/手填 IP 直连”的引导（Android 端也没实测过这条） |
| 5.3 | **本地网络权限** | 无 | iOS 14+ 首次 TCP 连接会弹「允许访问本地网络」；拒绝后请求全部超时且没有明显报错 | 首次连接时主动触发弹窗并给文案；连接医生检查并指引「设置 → 隐私与安全性 → 本地网络」 |
| 5.4 | **原图保存位置** | MediaStore：`DCIM/Z50II Connect`、`Movies/Z50II Connect`，相册与文件管理器都能看（同一份文件） | iOS 没有公共媒体库目录，只能在「照片」App 和 App 自己的 Documents（「文件」App 可见）之间选 | **已确认：全部原文件只存一份、放在一起** —— 「文件」App → 我的 iPhone → `Z50II Connect`（即 App 的 `Documents` 目录，开启 `UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`）。JPG / HEIF / NEF / MOV / MP4 都在同一个文件夹、保留原文件名；不往「照片」App 写第二份。App 内浏览/预览（含 NEF 离线预览）照常；以后想要“同时存一份到照片 App”再加开关，默认关 |
| 5.5 | **诊断能力** | 可读 SSID、VPN、电池优化、SnapBridge 占用 | 读 SSID 要定位权限；VPN 可粗查；无电池优化/应用占用对应概念 | 连接医生检查项改成 iOS 可查项；读不到的显示“请在系统设置确认”的指引 |
| 5.6 | **通知与恢复提醒** | 进度通知 + WorkManager 每 15 分钟恢复提醒 | 无持续进度通知；`BGTaskScheduler` 无法维持相机连接 | 进度在 App 内显示；可选：传输中切后台前发一条本地通知提示“回到 App 继续”；不做后台提醒 |
| 5.7 | **个人热点网段** | 私有 /24 探测 | iPhone 热点常见 `172.20.10.0/28`（可用地址很少） | 用本机 IP + netmask 算网段，不写死 /24；遇到 `/32` 或异常直接退到手动 IP |
| 5.8 | **无法编程的提醒** | — | 相机 Wi-Fi 无互联网时，系统可能自动切回有网的 Wi-Fi | 首次连接页与连接医生给醒目的「保持 相机 Wi-Fi / 关闭无线局域网助理」提示；失败时给步骤 |

**5.4 补充：iOS 文件沙箱的实际使用注意（已评估，不影响主体流程）**
- 每个 App 有自己的沙箱（`Documents` / `Library` / `tmp`），别的 App 默认看不到。开启 `UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace` 后，系统「文件」App 能看到 `我的 iPhone → Z50II Connect`（系统窗口，不是共享目录）。别的 App 要用，走分享/文件选择器导入，会**拷贝一份**到它自己的沙箱。
- 不会自动出现在系统「照片」App（省掉相册权限）；在 App 内预览或从「文件」App 看，要发出去用分享面板（App 内给已导入项加「分享」按钮）。
- **卸载 App 会连 `Z50II Connect` 文件夹一起删**（与 Android 外部存储不同）；要保留先在「文件」App 里拷到 iCloud Drive 或别处。App 内关于页写明。
- 用户可能在「文件」App 里删除/移动文件：进页面或启动时校验本地文件是否存在，不存在则标「本地文件已失效（可重新下载）」，台账不丢。
- 大文件目录设为 `isExcludedFromBackup`，不参与 iCloud 备份，避免撑爆备份空间。
- 传输完成判定语义不变：`.part` 写完 → fsync → 校验 → 原子移动到 `Z50II Connect` → 台账事务成功，之后才算“已导入”、才允许「传完删除相机原片」。

---

## 6. 没有真机，怎么防真机翻车（验证分层）

### 6.1 本地与 CI
- 本机是 Windows、无 Xcode：**iOS 构建与测试放在 GitHub Actions macOS runner**（公开仓库免费额度；当前仓库 `NameLiHua/Z50II-Connect` 为公开仓库）。若你有 Mac 可用，也能本地跑同样命令。
- CI 流水线（`.github/workflows/ios.yml`）：
  1. `swift test`（`PTPCore` 全部单测 + 模拟相机端到端）
  2. `xcodebuild build`（iPhone Simulator）
  3. `xcodebuild test`（Simulator 单元测试 + 少量 UI 烟测）
  4. `xcodebuild archive`（`CODE_SIGNING_ALLOWED=NO`）→ 打包未签名 IPA 作为 artifact，并打印体积
- 每次推送对应阶段 gate：单测不过不进入下一阶段。

### 6.2 模拟器「伪真机」端到端
- 仅在 `DEBUG` / UITest 构建里内置一个「模拟相机」入口：在 App 进程内起 `DemoPtpServer` 监听 `127.0.0.1:<port>`，连接页手动输入该 IP/端口即可**在模拟器里把完整主干跑一遍**：六步连接 → 索引 → 网格缩略图 → 预览 → 下载（含断线注入）→ 校验 → 落盘/相册 → 锁定规划 → 即拍差集。Release 构建不包含该入口（`#if DEBUG`），不影响体积。

### 6.3 真机冒烟清单（拿到 iPhone + Z50II 后按序做，12 条，全过才算「流程走通」）

> 已确认：**先把 App 做出来，真机验证以后再考虑**。清单先放在这里，拿到设备时直接照着做。
1. 安装（签名方式见 §7）→ 首次启动 → 本地网络权限弹窗出现并允许。
2. 手机开个人热点（5GHz，≥8 位密码）→ 相机按连接页 STA 步骤连上 → 回 App 点扫描 → 发现 IP。
3. 六步卡片全部亮起；相机信息正确（`NIKON Z 50II`、固件、卡容量）。
4. 自动配对成功 → 相机退出「连接向导」；退出连接界面再进，连接不断。
5. 浏览：首屏先出网格，后台补齐进度；滑动加载缩略图；筛选（RAW/视频/未导入/已锁定）即时生效；日期分组。
6. 预览：左右滑动、底部状态与按钮完整可见；NEF 已导入后离线可看高清预览；视频已导入可播放。
7. 下载 10 张混合（JPG+NEF）→ 文件进「照片」/ Files；大小与原图一致；重复下载不重复保存。
8. 断连续传：传输中关开相机 Wi-Fi 两次 → 自动重连 → 进度不归零，最终 SHA-256 校验通过；中途杀 App 重开继续。
9. 锁定：关「导入之前锁定」首扫建基线不传 → 相机新锁一张 → 刷新锁定/监听 → 只传新锁的那张；重置基线语义正确。
10. 即拍：开启 → 相机拍 JPEG + 视频 → 数秒内自动入队并导入 → 断线后重连不重建基线、补传漏掉的。
11. 传完删除：打开确认弹窗 → 传完删除 JPEG；受保护 NEF 清保护后删除；传输失败/断网时不误删。
12. 连接医生 + 复制诊断摘要（脱敏，不含 Wi-Fi 密码）；回前台自动重连。

### 6.4 无真机做不到、只能真机确认的项目（提前说清楚）
- 真实 Z50II 的握手时序、配对 `0x9439/0x952B/0x935A` 实际返回值、相机热点网关/网段、iPhone 热点网段下的发现成功率
- `NEHotspotConfiguration` 弹窗与权限、Photos 写入 RAW 的实际表现
- 真机性能（10,000+ 对象滑动、大视频续传、内存）
- 系统切网/休眠/锁屏的实际时序

---

## 7. 工程结构与技术选型

```
ios/
├─ Package.swift                 # SwiftPM：PTPCore（库，跨平台）+ PTPCoreTests
├─ Sources/PTPCore/              # 纯 Swift，不依赖 UIKit（macOS/Linux 可测）
│   ├─ PtpProtocol.swift         # 字节编解码、ObjectInfo、配对码、事件
│   ├─ PtpIpClient.swift         # 双通道客户端（Transport 抽象）
│   ├─ TransferLogic.swift       # 分块、重试、校验、格式、指纹、LockedPlanner
│   ├─ NefEmbeddedJpeg.swift     # TIFF/SubIFD 内嵌 JPEG 提取
│   ├─ DemoPtpServer.swift       # 模拟相机（移植自 Kotlin）
│   └─ Transport.swift           # 协议；生产实现用 Network.framework
├─ Tests/PTPCoreTests/           # 22 条移植单测 + 端到端
├─ App/                          # SwiftUI iOS App（XcodeGen project.yml 生成工程）
│   ├─ App/                      # App entry, AppModel, 主题
│   ├─ Screens/                  # Connect / Live / Library / Locked / Settings / Preview / Queue
│   ├─ Services/                 # ConnectionService, IndexService, ThumbService,
│   │                            # TransferEngine, LiveCaptureService, PhotoSaver,
│   │                            # ConnectionDoctor, DiagnosticLog
│   ├─ Storage/                  # SQLite 封装 + 7 张表
│   └─ Resources/Info.plist      # 权限文案、Files 可见、屏幕常亮说明
├─ project.yml                   # XcodeGen 工程定义
└─ .github/workflows/ios.yml     # macOS CI
```

- **语言/框架**：Swift（Swift 6 并发检查）、SwiftUI、`Network.framework`、`CryptoKit`、`Photos`、`AVFoundation`、系统 `libsqlite3`。
- **零第三方依赖**：不引包管理器依赖（避开体积与构建不确定性）。
- **最低系统**：iOS 16.0（覆盖足够广；若要 iOS 17+ 可改一行）。
- **并发模型**：连接 / 索引 / 缩略图 / 传输 / 即拍各一个 actor；UI 状态在 `@MainActor`；同 Android 的“单连接串行 + 优先级队列”语义。
- **Git**：在 `ios` 分支开发；每个里程碑打 tag（`ios-m1-core`、`ios-m2-connect` …）；`main` 不动；文档仍进 `docs/`。
- **构建与安装**：CI 产出未签名 IPA；真机安装需要一个 Apple ID — 免费账号（7 天有效，用 Sideloadly / AltStore 之类从 Windows 侧载）或付费开发者账号（TestFlight / 直接安装）。到时再定。
- **功能数量**：§3 共 **61 项**（连接 10 + 浏览 11 + 锁定 10 + 即拍 8 + 传输 13 + 设置/UI 9）。

---

## 8. 分阶段计划与每个阶段的「完成标准」

| 阶段 | 内容 | 完成标准（CI 全绿才算过） |
| --- | --- | --- |
| **M0**（当前） | 本方案 + 功能总表定稿；确认 §9 的决策点 | 你确认方案 |
| **M1 协议核心** | `PTPCore` Swift 包：协议/客户端/传输逻辑/NEF/模拟相机；22 条单测 + 模拟相机端到端 | `swift test` 全绿；端到端结果与 `docs/baseline.md` §3 逐项一致 |
| **M2 连接主干** | iOS App 骨架 + SQLite 7 表 + 连接页（两拓扑/六步/发现/手动 IP/重连/配对/诊断）+ 模拟器内「模拟相机」入口 | 模拟器里走通六步连接→配对→断线重连；UI 烟测通过 |
| **M3 浏览** | 索引同步、缩略图双层缓存、网格、筛选、日期分组、多选、预览（滑动/预取/NEF 离线/视频）、浏览页删除开关 | 模拟器对模拟相机完成「索引→网格→预览→筛选→多选」；对应单测/集成全绿 |
| **M4 传输** | 持久队列、分块自适应、断点续传、校验、保存（Files 单一目录 `Z50II Connect`）、去重台账、暂停/速度/ETA、失败重试、传完删除、补删 | 模拟相机故障注入：断线续传 SHA-256 一致；杀进程重开续传；删除只在成功后发生；单测全绿 |
| **M5 锁定** | LockedPlanner、基线/重置、增量监听、实时刷新、刷新锁定、观察名单、锁定页 UI | 模拟相机下 L01–L10 的 U/I 项全绿；模拟器 UI 通过 |
| **M6 即拍** | LiveSeen 基线、三路发现、格式过滤、优先级、重连补传、即拍记录、即拍删除重试、页面 UI | 模拟相机遇见新对象：事件/队列/轮询三路各自能发现并入队；断线重连补传；模拟器通过 |
| **M7 收尾** | 设置页全项、主题/白色科技感视觉、队列子页、迷你传输条、诊断摘要、未签名 IPA 构建与体积上报 | 模拟器截图对照；IPA 体积 < 10 MB；功能表全部有状态 |
| **M8 真机** | 你拿到 iPhone 后按 §6.3 的 12 条冒烟；修问题；打 tag | 12 条全过 = 「流程走通」 |

> 顺序理由：M1 先把最容易出错、且能完全自动验证的协议层钉死；M2–M4 是主干（连接→浏览→传输）；M5/M6 复用 M4 的队列，是两条业务支线；M7 视觉与细节不阻塞主线。

---

## 9. 已确认的决策（2026-12-24）

1. **后台限制**：✅ 接受 —— iOS 只在 App 前台传输/即拍；切后台/锁屏暂停，回前台自动重连接着传。Android 上实际也是前台使用，影响很小。
2. **原图保存**：✅ **全部放一处、只存一份** —— 所有原文件进「文件」App → 我的 iPhone → `Z50II Connect` 文件夹（App 的 Documents 目录）；不往「照片」App 另存。
3. **构建环境**：✅ 用 GitHub Actions 的 macOS runner 编译和测试（公开仓库免费）；本机 Windows 不装 Xcode。
4. **最低系统**：✅ iOS 16.0。
5. **连接方式**：✅ 主打「相机连我的手机热点」并只负责跑通这一条；「手机连相机 Wi-Fi」入口保留但不主打，不调用 `NEHotspotConfiguration`，只给系统设置手动加入的引导（Android 端也没实测）。
6. **真机验证**：✅ 先把 App 做出来，真机验证以后再说（§6.3 清单届时用）。

---

## 10. 立即下一步

方案已确认，直接进入 **M1**：建 `ios` 分支与 `ios/` 目录 → `PTPCore` Swift 包 → 移植 `PtpProtocol` / `PtpIpClient` / `TransferLogic` / `NefEmbeddedJpeg` / `DemoPtpServer` → 跑通 22 条移植单测 + 模拟相机端到端，并把 CI 跑绿。M1 完成时给你一份「协议层等价性报告」（每条单测对 Android 的结果对照）。