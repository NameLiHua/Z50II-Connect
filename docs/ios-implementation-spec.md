# iOS 版详细实施文档（Z50II Connect for iOS）

> 日期：2026-12-24 ｜ 上游文档：`docs/ios-migration-plan.md`（方案与功能总表，已确认）
> 基线：Android `main` `11f11dd`（V3.1）
> 本文档是“具体怎么实现”的施工图：模块、文件、接口、表结构、系统配置、测试与里程碑。

---

## 1. 工程与分支

| 项 | 约定 |
| --- | --- |
| 代码分支 | `ios`（从 `main` 切出；不动 `main`）；里程碑 tag：`ios-m1-core` … |
| iOS 代码目录 | `ios/`（SwiftPM 包 `PTPCore` + 后续的 `App/`） |
| 文档 | `docs/`（本文档、`ios-migration-plan.md`） |
| 构建/测试 | GitHub Actions `macos-15` runner：`swift test --package-path ios`；后续追加 `xcodebuild`（模拟器）与未签名 IPA |
| 本机 | Windows（无 Xcode / Swift），只写代码 + push；编译与测试由 CI 完成 |
| 依赖 | 零第三方依赖；系统框架：Foundation、Darwin(BSD socket)、CryptoKit、后续 Network 不使用、SQLite3、AVFoundation、UIKit/SwiftUI |

---

## 2. SwiftPM 结构（M1 交付）

```
ios/
├─ Package.swift
├─ Sources/PTPCore/
│  ├─ Ptp.swift               # 常量、类型、PtpDatasets 解析、LeReader/LeWriter、PtpPackets 帧
│  ├─ SocketChannel.swift     # BSD socket：connect(超时)/readExact/writeAll/readTimeout/EOF
│  ├─ PtpIpClient.swift       # PTP/IP 客户端（双通道、事件线程、配对、分块下载、删除）
│  ├─ TransferLogic.swift     # MediaKinds / TransferFormat / 指纹 / 校验 / LockedPlanner / 分块 / 重试
│  ├─ NefEmbeddedJpeg.swift   # TIFF IFD/SubIFD 内嵌 JPEG 提取
│  └─ DemoPtpServer.swift     # 模拟相机（与 Kotlin 版同行为）+ DemoMedia
└─ Tests/PTPCoreTests/
   ├─ PtpProtocolTests.swift
   ├─ TransferLogicTests.swift
   ├─ NefEmbeddedJpegTests.swift
   ├─ PtpIpClientTests.swift
   └─ EndToEndTests.swift     # 模拟相机端到端（baseline §3 的期望值）
```

### 2.1 移植对照（Kotlin → Swift）

| Kotlin | Swift | 说明 |
| --- | --- | --- |
| `PtpProtocol.kt: Ptp` | `Ptp.swift: enum Ptp` | 常量逐一照抄（端口/包类型/操作码/响应码/事件/格式码） |
| `PtpException : IOException` | `struct PtpException: Error { code: Int; message: String }` | 等价字段；`respParams` 一并带入 message |
| `PtpIpException` | `struct PtpIpException: Error` | `packetType`、`errorCode`、`message` |
| `LeReader` / `LeWriter` | `final class LeReader` / `final class LeWriter` | 同样的越界报错文本 `Dataset truncated: need n at pos of size`；`u32Array/u16Array` 不截断 |
| `PtpPackets.read/write(InputStream/OutputStream)` | `PtpPackets.read/write(SocketChannel)` | 8 字节头：`u32(length) + u32(type)`；长度 8..128MiB 校验；写后 flush（socket 无缓冲，直接 send） |
| `PtpIpClient`（`java.net.Socket` 阻塞模型 + `ReentrantLock`） | `final class PtpIpClient`（`SocketChannel` 阻塞模型 + `NSRecursiveLock`） | 逻辑逐行对应；事件线程用 `Thread`；`onEvent` / `onDisconnect` 回调 |
| `TransferLogic.kt` | `TransferLogic.swift` | 枚举 `ObjectKind` 用 `String` 原始值（`IMAGE/VIDEO/OTHER`，与 DB 一致） |
| `ObjectMeta.extension` | `ObjectMeta.ext` | `extension` 是 Swift 关键字；其余字段同名 |
| `Sha256`（JCA） | `enum Sha256`（CryptoKit `SHA256`） | `hex(text)` / `hex(bytes)` / `digest` / `ofFile(url)`；输出 lowercase hex |
| `MediaValidator.validate(File, ext, expectedSize)` | `MediaValidator.validate(fileURL: URL, ext: String, expectedSize: Int64)` | 同一顺序：存在 → 大小 → 前 32 字节文件头 → JPEG 末尾 EOI |
| `NefEmbeddedJpeg.extract(File)` | `NefEmbeddedJpeg.extract(fileURL: URL)` | `Data(mappedIfSafe)` + 相同的 IFD 遍历/depth≤4/visited/≤32MiB 规则 |
| `DemoPtpServer` / `DemoMedia` | `DemoPtpServer.swift` | BSD listen/accept + 同样故障注入 hook、同一 `FORMAT_CYCLE`、同一确定性字节生成 |
| `DemoPtpServer.kt` 的 `LinkedHashMap` | `objects: [Int: DemoObject]` + `snapshot*` 按 handle 排序 | 句柄单调递增，等价于插入序 |

### 2.2 PTPCore 公开接口（Swift 签名）

```swift
// Ptp.swift
public enum Ptp { /* constants + responseName/eventName */ }
public struct PtpException: Error { public let code: Int; public let message: String }
public struct PtpIpException: Error { public let packetType: Int; public let errorCode: Int; public let message: String }
public struct PtpPacket { public let type: Int; public let payload: [UInt8] }
public final class LeReader { init(_ data: [UInt8]); func u8/u16/u32/i32/u64/bytes/skip/ptpString/u16Array/u32Array() throws }
public final class LeWriter { @discardableResult func u8/u16/u32/u64/write/ptpString(...) -> LeWriter; func toBytes() -> [UInt8] }
public enum PtpPackets { static func read(_ ch: SocketChannel) throws -> PtpPacket; static func write(_ ch: SocketChannel, type: Int, payload: [UInt8]) throws }
public struct PtpDeviceInfo / PtpStorageInfo / PtpObjectInfo / PtpEvent
public enum PtpDatasets { parsePairingCode / parseDeviceInfo / parseStorageIds / parseStorageInfo /
                          parseObjectHandles / parseObjectInfo / parseEvent / parseNikonEvents /
                          parseCaptureTimeMs / parseDateTimeOrNull }

// SocketChannel.swift
public final class SocketChannel {
    init()                                  // 客户端用
    init(acceptedFD: Int32)                 // 服务端用
    func connect(host: String, port: Int, connectTimeoutMs: Int, readTimeoutMs: Int) throws
    func setReadTimeout(ms: Int) throws
    func readExact(_ n: Int) throws -> [UInt8]
    func writeAll(_ bytes: [UInt8]) throws
    func close()
    var isClosed: Bool { get }
}

// PtpIpClient.swift
public final class PtpIpClient {
    init(host: String, port: Int = Ptp.DEFAULT_PORT, friendlyName: String = "Z50II Connect",
         guid: [UInt8] = PtpIpClient.DEFAULT_GUID, connectTimeoutMs: Int = 5_000,
         readTimeoutMs: Int = 20_000, onEvent: @escaping (PtpEvent) -> Void = { _ in },
         onDisconnect: ((Error?) -> Void)? = nil)
    var initAck: PtpInitAck? { get }
    var isClosed: Bool { get }; var isSessionOpen: Bool { get }; var eventsAvailable: Bool { get }
    func connect() throws -> PtpInitAck
    func openSession(sessionId: Int64 = 1) throws
    func closeSession()
    func getDeviceInfo() throws -> PtpDeviceInfo
    func getStorageIds() throws -> [Int64]
    func getNikonStorageIds() throws -> [Int64]
    func getStorageInfo(storageId: Int64) throws -> PtpStorageInfo
    func getObjectHandles(storageId: Int64, format: Int = 0, parent: Int64 = 0) throws -> [Int]
    func getObjectInfo(handle: Int) throws -> PtpObjectInfo
    func getThumb(handle: Int) throws -> [UInt8]
    func getLargeThumbnail(handle: Int) throws -> [UInt8]
    func getObject(handle: Int, sink: ([UInt8]) throws -> Void) throws -> Int64
    func getPartialObject(handle: Int, offset: Int64, length: Int, sink: ([UInt8]) throws -> Void) throws -> Int64
    func deleteObject(handle: Int) throws
    func getNikonEventQueue() throws -> [PtpEvent]
    func pairAsSmartDevice() throws -> String
    func ping() throws
    func close()
    static let DEFAULT_GUID: [UInt8]
    static func parseGuid(_ text: String) throws -> [UInt8]
}

// TransferLogic.swift
public enum ObjectKind: String { case image = "IMAGE", video = "VIDEO", other = "OTHER" }
public enum MediaKinds { extensionOf / kindOf / isRaw / isHeif / isJpeg / isVideo / mimeType / mediaStoreCollection / relativeDir }
public enum MediaCollection { case images, video, downloads }
public enum TransferFormat: String, CaseIterable { case all = "ALL", jpeg = "JPEG", raw = "RAW"; func accepts(...); func acceptsManual(...); static func fromName(_:) }
public struct ObjectMeta: Equatable { storageId, handle, filename, formatCode, size, protection, ext, kind, fingerprint; var isProtected }
public enum LogicalFingerprint { static func of(filename: String, size: Int64) -> String }
public enum Sha256 { hex(String)/hex([UInt8])/digest([UInt8])/ofFile(URL) }
public struct ValidationResult { exists, sizeOk, headerOk, detail; var ok }
public enum MediaValidator { static func validate(fileURL: URL, ext: String, expectedSize: Int64) -> ValidationResult }
public struct LockedPlan { baselineToRecord, toTransfer, protectedCount, skippedByBaseline, skippedImported, skippedByFormat, baselineApplied }
public enum LockedPlanner { static func plan(protectedObjects:existingBaseline:baselineInitialized:importPreviouslyLocked:importedFingerprints:format:includeVideos:alreadyQueuedFingerprints:) -> LockedPlan }
public final class ChunkPolicy { init(initialBytes:maxBytes:minBytes:); var currentBytes; onChunkSuccess(); onNetworkFailure(); reset() }
public enum RetryPolicy { static let MAX_ATTEMPTS = 5; canRetry; backoffMs }

// NefEmbeddedJpeg.swift
public enum NefEmbeddedJpeg { static func extract(fileURL: URL) -> [UInt8]? }

// DemoPtpServer.swift
public final class DemoPtpServer {
    init(requestedPort: Int = 0, initialObjects: Int = 120, rejectGuid: [UInt8]? = nil) throws
    @discardableResult func start() -> DemoPtpServer
    var port: Int { get }; var host: String { get }   // "127.0.0.1"
    var connectionCount: Int64 { get }
    // 故障注入 hooks（与 Kotlin 同名）
    var failNextInit / sessionAlreadyOpenOnce / busyNextCommand / partialUnsupported: Bool
    var dropNextPartialAfterBytes: Int64; var strictPartialLimit: Bool
    var lastSessionOpenCount: Int; var pairingMode: Bool { get }; var paired: Bool { get }; var pairingCompleteCount: Int { get }
    let pairingCode: String  // "1472"
    func snapshotObjects() -> [DemoObject]; func snapshotHandles() -> [Int]; func snapshotVendorEvents() -> [PtpEventRecord]
    func addPhoto(name: String? = nil, ext: String = "JPG", forceProtected: Bool? = nil) -> Int
    func setProtected(handle: Int, protected: Bool)
    func queueVendorEvent(code: Int, param: Int64)
    func pushEvent(code: Int, _ params: Int64...)
    func simulateCapture(ext: String = "JPG") -> Int
    func forceDisconnectClients()
    func close()
    static let CARD_STORAGE_ID: Int64 = 0x00010001; static let SDRAM_STORAGE_ID: Int64 = 0xFFFFFFFF
}
public enum DemoMedia { static let thumbJPEG: [UInt8]; static let largeJPEG: [UInt8]; static func range(_ obj: DemoPtpServer.DemoObject, _ offset: Int64, _ length: Int) -> [UInt8] }
```

### 2.3 与 Kotlin 的关键差异（只列实现层，不改变行为）

1. 异常 → Swift `Error`（`PtpException` / `PtpIpException` / `PtpIOError` / `SocketError`）；调用点用 `try` + `do/catch`，`catch let e as PtpException` 按 `e.code` 分支。
2. socket：`java.net.Socket` → `SocketChannel`（BSD socket，`SO_NOSIGPIPE` 防 SIGPIPE、`TCP_NODELAY`、`SO_KEEPALIVE`、`SO_RCVTIMEO` 读超时、非阻塞 connect + `poll` 实现连接超时）。
3. `ReentrantLock` → `NSRecursiveLock`；`DemoPtpServer` 的 `lock` 用 `NSRecursiveLock`（同一线程会重入，如 DELETE 内再 `queueVendorEvent`）。
4. 线程：`Thread`（`ptp-event-reader`、`demo-ptp-accept`、`demo-ptp-session-*`），与 Kotlin 线程模型一致。
5. `Thread.sleep(350)` 的握手延迟、`soTimeout` 从 5s 变 45s 等时序点原样保留。
6. 日期解析：`LocalDateTime` → `DateFormatter`/`DateComponents`（本地时区），格式串与正则一致。

---

## 3. 数据层（App 阶段，SQLite3）

数据库文件：`Application Support/z50ii.sqlite`（App 沙箱）。7 张表与 Android Room 同名同字段（`mediaUri` 在 iOS 存 `Documents/Z50II Connect` 下的相对路径）。DDL：

```sql
CREATE TABLE cameras (
  cameraKey TEXT PRIMARY KEY, name TEXT NOT NULL,
  lastHost TEXT NOT NULL DEFAULT '', lastPort INTEGER NOT NULL DEFAULT 15740,
  lastTopology TEXT NOT NULL DEFAULT '', lastConnectedAt INTEGER NOT NULL DEFAULT 0);

CREATE TABLE camera_objects (
  cameraKey TEXT NOT NULL, storageId INTEGER NOT NULL, handle INTEGER NOT NULL,
  filename TEXT NOT NULL DEFAULT '', ext TEXT NOT NULL DEFAULT '', format INTEGER NOT NULL DEFAULT 0,
  kind TEXT NOT NULL DEFAULT 'OTHER', size INTEGER NOT NULL DEFAULT 0,
  width INTEGER NOT NULL DEFAULT 0, height INTEGER NOT NULL DEFAULT 0,
  protection INTEGER NOT NULL DEFAULT 0, captureTimeMs INTEGER,
  captureDate TEXT NOT NULL DEFAULT '', thumbSize INTEGER NOT NULL DEFAULT 0,
  infoLoaded INTEGER NOT NULL DEFAULT 0, fingerprint TEXT NOT NULL DEFAULT '',
  imported INTEGER NOT NULL DEFAULT 0, importedSha256 TEXT, updatedAt INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (cameraKey, storageId, handle));
CREATE INDEX idx_objects_camera ON camera_objects(cameraKey);
CREATE INDEX idx_objects_camera_protection ON camera_objects(cameraKey, protection);
CREATE INDEX idx_objects_camera_info ON camera_objects(cameraKey, infoLoaded);
CREATE INDEX idx_objects_camera_fp ON camera_objects(cameraKey, fingerprint);

CREATE TABLE locked_baseline (
  cameraKey TEXT NOT NULL, cardKey TEXT NOT NULL, fingerprint TEXT NOT NULL, createdAt INTEGER NOT NULL,
  PRIMARY KEY (cameraKey, cardKey, fingerprint));

CREATE TABLE locked_card_state (
  cameraKey TEXT NOT NULL, cardKey TEXT NOT NULL, initialized INTEGER NOT NULL, updatedAt INTEGER NOT NULL,
  PRIMARY KEY (cameraKey, cardKey));

CREATE TABLE import_ledger (
  cameraKey TEXT NOT NULL, fingerprint TEXT NOT NULL, sha256 TEXT NOT NULL, filename TEXT NOT NULL,
  size INTEGER NOT NULL, mediaUri TEXT, importedAt INTEGER NOT NULL,
  PRIMARY KEY (cameraKey, fingerprint));
CREATE INDEX idx_ledger_sha ON import_ledger(cameraKey, sha256);

CREATE TABLE transfer_tasks (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  cameraKey TEXT NOT NULL, storageId INTEGER NOT NULL, handle INTEGER NOT NULL,
  filename TEXT NOT NULL, ext TEXT NOT NULL, kind TEXT NOT NULL, format INTEGER NOT NULL,
  totalBytes INTEGER NOT NULL, committedOffset INTEGER NOT NULL DEFAULT 0,
  chunkBytes INTEGER NOT NULL DEFAULT 1048576, status TEXT NOT NULL DEFAULT 'QUEUED',
  attempts INTEGER NOT NULL DEFAULT 0, error TEXT, remoteFingerprint TEXT NOT NULL,
  priority INTEGER NOT NULL DEFAULT 0, mode TEXT NOT NULL DEFAULT 'BROWSE', mediaUri TEXT,
  deleteAfterTransfer INTEGER NOT NULL DEFAULT 0, deleteDone INTEGER NOT NULL DEFAULT 0,
  deleteError TEXT, createdAt INTEGER NOT NULL, updatedAt INTEGER NOT NULL);
CREATE INDEX idx_tasks_status ON transfer_tasks(status);
CREATE INDEX idx_tasks_obj ON transfer_tasks(cameraKey, storageId, handle, totalBytes);

CREATE TABLE live_seen (
  cameraKey TEXT NOT NULL, storageId INTEGER NOT NULL, handle INTEGER NOT NULL, seenAt INTEGER NOT NULL,
  PRIMARY KEY (cameraKey, storageId, handle));
```

`UserDefaults` 存 `AppSettings`，字段与 `SettingsStore.kt` 一一对应：`importPreviouslyLocked`、`transferFormat`、`autoReconnect`、`liveModeEnabled`、`lockedWatchEnabled`、`lastTopology`、`lastSsid`、`lastHost`、`lastPort`、`diagnosticsEnabled`、`autoPairSmartDevice`、`smartPairedCameraKey`、`deleteAfterBrowse/Video/Locked/Live`、`darkTheme`、`queuePaused`。

任务状态常量：`QUEUED / PARTIAL / WAITING_RETRY / VERIFYING / FAILED / COMPLETED / CANCELLED`。
模式常量：`BROWSE / VIDEO(兼容) / LOCKED / LIVE`。优先级：`LIVE 100 / LOCKED 30 / BROWSE 20`。

---

## 4. App 层设计（M2–M7）

### 4.1 服务（Services/，每个服务对应一个 actor 或串行队列）

| 服务 | 对应 Android | 职责与关键接口 |
| --- | --- | --- |
| `SettingsStore` | `SettingsStore.kt` | `UserDefaults` 读写 + `@Published` 状态 |
| `DiagnosticLog` | `DiagnosticLog.kt` | 内存环形日志 + 文件持久化；`summary()` 脱敏摘要 |
| `ConnectionService` | `ConnectionManager.kt` | 六步状态机 `ConnectStep`/`StepState`；`connectHotspot(host:)`、`connectCameraWifiManual()`、`tryAutoConnect()`、`retryLast()`、`disconnect()`、`pairCamera()`、`maybeAutoPair`；断线无限重连退避 `1/2/4/8/15s`；`scanHotspotHosts()` 用 netmask 计算地址范围并发探测 15740（`NWConnection` 或短超时 `SocketChannel`） |
| `IndexService` | `IndexRepository.kt` / `MainViewModel` | 连接后 `GetObjectHandles` 落库 → `skeleton` → 后台顺序 `GetObjectInfo` 补齐（`infoLoaded`）；`syncProgress`；增量新句柄；已删除句柄清理 |
| `ThumbService` | `ThumbRepository.kt` / `ThumbCache.kt` | 内存 512 项 LRU + 磁盘 450 MB LRU（`Caches/thumbs_v2/{key}_s.jpg|_l.jpg`）；两級回退；single-flight；连续失败 2 次会话内跳过；磁盘 I/O 在后台队列 |
| `TransferEngine` | `TransferManager.kt` | 持久队列（`transfer_tasks`）；调度优先级 传输块0→可见缩略图1→预览2→索引3→保护位4；每任务 `ChunkPolicy`；每块写 `.part` + `fsync` + 更新 `committedOffset/chunkBytes/attempts`；异常截断至 committedOffset；校验 `MediaValidator` + 流式 SHA-256；成功 → 原子 `rename` 到 `Documents/Z50II Connect/<filename>` → 台账事务 → 删除 `.part` → （若开启）`0x100B` 删除（受保护先 `0x1012`）；`DeviceBusy` 删除重试 0.5/1/1.5s、3s×5；`queuePaused` 块边界暂停；速度/ETA 滑动窗口；失败 5 次隔离；重试/取消/重试全部失败/取消全部 |
| `LockedService` | `pollLockedChanges` / `LockedPlanner` | 锁定页可见 1.5s / 仅监听 3.5s 轮询；每轮新句柄入库 + 轮转复核 12 项；`downloadLocked()` 缓存快速入队（最多 32 条未锁复核）；`refreshLocked()` 全量重读保护位 + 进度；`resetBaseline()`；增量监听 `0x4007`（350ms 去抖）+ 重连补扫；新对象观察名单（每批 16、TTL 10 分钟）自动同步保护位 |
| `LiveCaptureService` | `LiveCaptureEngine.kt` | 开启即拍：`LiveSeen` 基线；三路发现（事件 `0x4002/0xC101/0x400D`；`0x90C7` 队列；2.2s 差集轮询）；格式过滤（照片+视频）；新对象先写 `LiveSeen` 再入队 `MODE_LIVE`；重连不重建基线；`resumeIfEnabled` |
| `ConnectionDoctor` | `ConnectionDoctor.kt` | iOS 检查项：本地网络权限（首连引导）、Wi-Fi 开关/当前 SSID（可选定位权限）、私有 IPv4、飞行模式、低电量；跳系统设置；复制诊断摘要 |
| `FileStore` | `MediaPublisher.kt` | `Documents/Z50II Connect` 目录管理：`.part` 临时目录（`tmp/` 或 `Caches/downloads/`）、原子移动、`isExcludedFromBackup`、本地文件存在性校验（文件被「文件」App 删除时标失效） |
| `PhotoPreview` | `PhotoPreviewOverlay` | 大图源：相机（`0x90C4` → `GetThumb`）或本地文件；已导入 NEF 用 `NefEmbeddedJpeg.extract` 写大图缓存；视频用 `AVURLAsset` 取时长、`AVPlayer`/`QuickLook` 播放 |

### 4.2 页面（Screens/，SwiftUI）

| Tab / 页面 | 对应 Android | 主要元素 |
| --- | --- | --- |
| 即拍（首页，默认选中） | `LiveScreen.kt` | hero 卡（闪电圆环 + 状态胶囊 + 琥珀渐变“开启即拍即传”/“关闭即拍即传”）；`传完删原片` 开关（确认弹窗）；统计；即拍记录默认 2 条 + 显示全部/收起 |
| 浏览 | `LibraryScreen.kt` | 标题 + 状态点；“共 N 张 · 已导入 M / 当前 N 项”；单排筛选（全部/RAW/JPEG/视频/已导入/未导入/已锁定/未锁定）；日期分组；网格（选择圈常显、RAW/视频/已导入/锁定角标）；吸底栏（全选/取消/下载(n)）；「↑ 最新」 |
| 锁定 | `LockedScreen.kt` | hero（锁圆环 + 摘要 + 渐变“下载锁定内容”）；刷新锁定；重试全部失败；折叠「锁定设置」（导入之前锁定、锁定增量监听、重置基线、传完删原片、i 说明）；列表（缩略图/大小/日期/状态/重试/下载） |
| 设置 | `SettingsScreen.kt` | 外观（白色/深色）；传输（格式、队列卡 2 条 + 查看全部任务、暂停/继续、取消全部、重试失败）；连接（自动重连、自动配对、连接医生、配对相机、断开）；诊断（日志折叠、复制摘要）；关于（本机处理、无账号、文件位置说明、卸载会删文件提示） |
| 连接页 | `ConnectScreen.kt` | 两入口卡（主推「相机连我的手机热点」；「手机连相机 Wi-Fi」引导系统设置手动加入）；六步进度；扫描结果/手动 IP；折叠「查看操作步骤」（STA 文案）；连接医生入口 |
| 全屏预览 | `PhotoPreviewOverlay` | 黑底、左右滑 `n/N`、顶部文件名/格式/大小/分辨率/时间、底部状态 + 全宽主按钮（下载 / 下载并删除 / 重试 / 播放 / 分享）、多选勾选 |
| 队列子页 | 队列子页 | 全部任务、状态、进度、速度/ETA、单任务取消/重试 |

### 4.3 关键流程时序

**连接（热点模式）**：用户开个人热点 → 相机按 STA 步骤连上 → App `scanHotspotHosts()`（上次成功 IP 优先；否则枚举本机 en0 的 IPv4+netmask 得主机范围并发测 15740；可手填 IP）→ `PtpIpClient.connect()`（TCP + 350ms + Init_Command + Init_Event）→ `openSession` → `GetDeviceInfo`/`GetStorageIDs`/`GetStorageInfo`/`GetObjectHandles` → 自动配对 `pairAsSmartDevice()`（可关）→ 进入已连接态，写 `cameras` 最近连接。

**下载**：入队（`transfer_tasks`，按模式给 priority）→ 调度器取最高优先级 runnable → `.part` 文件按 `committedOffset` 截断 → 循环 `getPartialObject(offset, chunk)` → 写 + `fsync` → 更新 DB（OFFSET/chunk/attempts）→ `ChunkPolicy.onChunkSuccess/onNetworkFailure` → 完成后 `MediaValidator.validate` + 流式 SHA-256 → 原子 `rename` 到 `Documents/Z50II Connect` → 事务：`import_ledger` + 对象 `imported=1` + 任务 `COMPLETED` + 删 `.part` → 可选删除相机对象。

**锁定**：`downloadLocked()` → 若无基线且开关关：全扫 `GetObjectInfo` → `LockedPlanner.plan()` 记基线、不入队；否则用缓存（最多 32 条未锁复核）→ `plan()` → 入队 `MODE_LOCKED`。监听 `0x4007` → 350ms 去抖读保护位 → `plan()` → 入队。

**即拍**：开启 → 枚举全部句柄写 `live_seen` 基线 → 启动三路发现 → 新句柄：先写 `live_seen` → 格式通过 → 入队 `MODE_LIVE`（优先级 100）。断线重连后不重建基线，差集补漏。

---

## 5. iOS 系统配置（App 阶段）

`Info.plist` 键：
- `NSLocalNetworkUsageDescription`：「需要访问本地网络，才能连接尼康 Z50II 相机（Wi‑Fi 直连，不经过互联网）。」
- `UIFileSharingEnabled = YES`、`LSSupportsOpeningDocumentsInPlace = YES`：让「文件」App 可见 `我的 iPhone → Z50II Connect`。
- `UILaunchScreen`（空字典即可）。
- 不申请相册权限（不写 Photos）；不申请定位权限（主流程不读 SSID；连接医生里的 SSID 项为可选项，无权限时显示指引）。
- 可选：`NSUserNotificationsUsageDescription` 无此键；本地通知不需要 plist 文案。

代码：`UIApplication.shared.isIdleTimerDisabled = true` 当即拍/传输进行中（可设置项，默认开启于即拍开启时）。

文件目录：`FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Z50II Connect", isDirectory: true)`；创建时设置 `isExcludedFromBackup = true`。
临时分片目录：`Caches/downloads/`（`.part` 文件，不参与备份）。
数据库：`Application Support/z50ii.sqlite`（不备份大文件；DB 可备份）。

---

## 6. 测试计划

### 6.1 22 条移植单测（与 Kotlin 同名同断言）

| Kotlin 测试类 | # | Swift 测试 | 覆盖 |
| --- | --- | --- | --- |
| `PtpProtocolTest` | 3 | `PtpProtocolTests` | ObjectInfo 跳过 ImageBitDepth、配对码解析、句柄数组 6000 不截断 |
| `PtpIpClientTest` | 10 | `PtpIpClientTests` | 握手/枚举/缩略图、删除前清保护、配对注册、断线偏移续传、严格分块上限、Init 被拒重试、Init 失败可重试、DeviceBusy 可恢复、事件+厂商队列、事件通道断开通知 |
| `TransferLogicTest` | 6 | `TransferLogicTests` | 类型与筛选、指纹、LockedPlanner 全分支、ChunkPolicy、RetryPolicy、MediaValidator+SHA-256 |
| `NefEmbeddedJpegTest` | 3 | `NefEmbeddedJpegTests` | IFD 链取最大 JPEG、无内嵌返回 nil、SubIFD 提取 |

### 6.2 模拟相机端到端（`EndToEndTests.swift`，对应 baseline §3）

1. 握手：`NIKON Z 50II` / `C 1.11` / `DEMO00000001` / 连接号 1；能力含 `GetPartialObject`、`0x90C4`、`0x90C7`。
2. 存储：SD `0x00010001` 卷标 `Z50II-128G`（128 GiB / 48 GiB free）；`0xFFFFFFFF` 判为 SDRAM。
3. 对象：120 个（JPG/NEF/HEIF/MOV/MP4 混合）；保护位 `handle % 17 == 0` 共 7 个。
4. 故障注入：handle 51（`DSC_0051.JPG`，210000 字节）写 150123 字节后断线 → offset 150123 续传 → 终文件与 `DemoMedia.range` SHA-256 一致、attempts=2。
5. 新拍：`simulateCapture()` 得 handle 121 → 事件通道 `ObjectAdded [121]`、`0x90C7` 队列 1 条、`GetObjectHandles` 含 121 共 121 个。
6. 配对：`pairAsSmartDevice()` 返回 `1472`、`paired=true`、`pairingMode=false`、`pairingCompleteCount=1`。
7. 删除：普通对象直接删；受保护对象先 `0x1012` 再删。

### 6.3 CI 流水线（`.github/workflows/ios.yml`）

- `on: push(branches: [ios, main], paths: ios/**, .github/workflows/ios.yml)` + `pull_request` + `workflow_dispatch`；concurrency `ios-${{ github.ref }}`
- job `ptp-core-tests`（`macos-15-intel`，20 分钟）：`swift --version` → `swift test --package-path ios`（M2 起同时跑 `PTPCoreTests` 27 条 + `AppCoreTests` 23 条 = 50 条）
- job `app-simulator-build`（`macos-15-intel`，35 分钟）：XcodeGen（优先用 runner 预装；没有则下载官方 release zip，**不再用 brew**——Intel runner 上 brew 安装超过 10 分钟仍未完成）→ `xcodegen generate` → `xcodebuild -project ios/App/Z50IIConnect.xcodeproj -scheme Z50IIConnect -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build`
- 后续 M4 追加模拟器 `xcodebuild test`（App 层 UI/集成测试）与 M7 未签名 archive → IPA artifact + 体积上报

---

## 7. 实施进度台账

| 里程碑 | 内容 | 状态 |
| --- | --- | --- |
| M0 | 方案 + 功能总表 | ✅ 已完成（`docs/ios-migration-plan.md`） |
| M1 | `PTPCore` Swift 包 + 22 条 XCTest + 模拟相机端到端 + CI | ✅ 已完成：CI `macos-15-intel` 27/27 通过（22 条移植 + 5 条端到端） |
| M2 | App 骨架 + SQLite 7 表 + 连接页/六步/发现/重连/配对/诊断 + 模拟器模拟相机入口 | ✅ 已完成：CI run `51521722678` 双 job 全绿——`swift test` 50/50（PTPCore 27 + AppCore 23），XcodeGen + `xcodebuild` iOS Simulator 构建通过（详见 §9） |
| M3 | 浏览（索引/缩略图/网格/筛选/日期/多选/预览/NEF/视频） | ✅ 已完成：commit `91ba2ea` + 修正 `6dcd31f`，tag `ios-m3-browse`；CI run `51525732185` 双 job 全绿（详见 §10） |
| M4 | 传输（队列/分块/续传/校验/落盘 Files/台账/暂停/速度/删除/补删） | ✅ 已完成：commit `5d27862`，tag `ios-m4-transfer`；CI run `51526836107` 双 job 全绿，`swift test` 65/65（PTPCore 27 + AppCore 38）（详见 §11） |
| M5 | 锁定（Planner/基线/监听/实时刷新/刷新锁定/观察名单/UI） | ✅ 已完成：commit `44be049`，tag `ios-m5-locked`；CI run `51528029380` 双 job 全绿，`swift test` 71/71（PTPCore 27 + AppCore 44）（详见 §12） |
| M6 | 即拍（基线/三路发现/过滤/优先级/补传/记录/UI） | ✅ 已完成：commit `bbc8c78`，tag `ios-m6-live`；编译修复 `11d4983`、测试对齐 `f6678a2`；CI run `51531700682` 三 job 全绿，`swift test` 75/75（详见 §13） |
| M7 | 收尾（设置/主题/队列子页/诊断/未签名 IPA + 体积） | ✅ 已完成：commit `4f76489` + `11d4983` + `f6678a2`，tag `ios-m7-final`；CI run `51531700682` 三 job 全绿；未签名 IPA 757 KB（`.app` 1.8 MB），Release `ios-m7-final` 已发布（详见 §14） |
| M8 | 真机（12 条冒烟） | ⬜ 待设备 |

---

## 8. M1 文件清单（本次要写的）

- `ios/Package.swift`
- `ios/Sources/PTPCore/Ptp.swift`
- `ios/Sources/PTPCore/SocketChannel.swift`
- `ios/Sources/PTPCore/PtpIpClient.swift`
- `ios/Sources/PTPCore/TransferLogic.swift`
- `ios/Sources/PTPCore/NefEmbeddedJpeg.swift`
- `ios/Sources/PTPCore/DemoPtpServer.swift`
- `ios/Tests/PTPCoreTests/PtpProtocolTests.swift`
- `ios/Tests/PTPCoreTests/TransferLogicTests.swift`
- `ios/Tests/PTPCoreTests/NefEmbeddedJpegTests.swift`
- `ios/Tests/PTPCoreTests/PtpIpClientTests.swift`
- `ios/Tests/PTPCoreTests/EndToEndTests.swift`
- `.github/workflows/ios.yml`

---

## 9. M2 交付记录（App 骨架 + 连接页）

### 9.1 新增模块 `AppCore`（`ios/Sources/AppCore/`，SwiftPM target，依赖 PTPCore + 系统 `sqlite3`）

| 文件 | 对应 Android | 说明 |
| --- | --- | --- |
| `AppSettings.swift` | `data/SettingsStore.kt` | `AppSettings` 18 字段与默认值逐项对齐；`SettingsStore: ObservableObject` 用 UserDefaults（key 名与 Android 相同），`rememberSuccess`（空 ssid 不覆盖）、`forgetConnection`、全部 `setXxx` |
| `DiagnosticLog.swift` | `data/DiagnosticLog.kt` | 滚动文件 `diagnostics.log`（>300KB 保留最后 1500 行），行格式 `MM-dd HH:mm:ss.SSS I\|W\|E/<tag> <msg>`，`readTail` / `clear` / `sizeBytes` |
| `AppDatabase.swift` | `data/Entities.kt` + `Daos.kt` + Room schema | 直接 SQLite3 建 7 张表（cameras / camera_objects / locked_baseline / locked_card_state / import_ledger / transfer_tasks / live_seen）与同名列、索引、默认值，`PRAGMA user_version = 2`；M2 提供 cameras、camera_objects 的读写与 schema 自检，其余表待 M3+ 加 DAO |
| `NetworkUtils.swift` | `ptp/NetworkUtils.kt` | `getifaddrs` 取私有 IPv4（跳过 loopback/down/虚拟前缀）；`portOpen`（SocketChannel 短超时）；`discoverHotspotHosts`（缓存 IP → 各接口 /24 的 1..254 → 192.168.1.1，64 并发、450ms 超时） |
| `ConnectionService.swift` | `ptp/ConnectionManager.kt` | 六步固定标题与 Android 一致；`connectHotspot(host:)`、`connectCameraWifiManual(host:)`（AP 备用，空 host 直接扫网段）、`retryLast`、`tryAutoConnect`、`disconnect`、`nudgeReconnect`、`recoverFromCommandFailure`、`scanHotspotHosts`、`pairCamera`；状态 `disconnected/preparing/connected/reconnecting/failed`，`SmartPairingState`；握手超时 5s / 读超时 12s；步骤 3 失败自动兜底扫描；存储卡过滤与相机命名、`cameraKey = z50ii-<序列号>` 规则同 Android；成功后 `cameras` upsert + `rememberSuccess`；0.7s 后自动配对（每相机每次进程只试一次）；断线自动重连退避 1s→2s→4s→8s→15s，`autoReconnect=false` 时转 failed；`disconnect` 的 CloseSession 放到后台线程避免阻塞 UI |
| `ConnectionDoctorCore.swift` | `ptp/ConnectionDoctor.kt`（平台无关部分） | 本地网络权限、本机局域网地址（含将扫描网段）、后台限制、当前连接、可能占用相机的应用；`summary` 输出“Z50II Connect 诊断摘要（yyyy-MM-dd HH:mm:ss）”+ `[status] title: detail` + 可选连接过程 |

与 Kotlin 的一处实现层差异：`PtpIpClient.openSession` 已内置 SESSION_ALREADY_OPEN → CloseSession → 重试的恢复逻辑（与 Android 客户端一致），因此步骤 5 在“会话残留”场景会自动恢复；`ConnectionService` 仍保留对 `DEVICE_BUSY` 等错误的提示分支。

### 9.2 App target（`ios/App/`，XcodeGen 工程 + SwiftUI，最低 iOS 16）

- `project.yml`：target `Z50IIConnect`，本地包 `PTPCore`（path `..`）依赖 `PTPCore` + `AppCore` 两个 product；`PRODUCT_BUNDLE_IDENTIFIER = com.z50iiconnect.app`；`MARKETING_VERSION = 0.1.0`；`.swift` 5.9；scheme `Z50IIConnect`。生成的 `.xcodeproj` 不入库（`.gitignore` 已加，CI 与本地均由 `xcodegen generate` 生成）
- `Info.plist`：`CFBundleDisplayName = Z50II Connect`、`NSLocalNetworkUsageDescription`、`UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`（文件 App 可见 `Documents/Z50II Connect`）、`ITSAppUsesNonExemptEncryption = false`、竖屏为主
- `Sources/AppModel.swift`：组装路径（`Application Support/Z50IIConnect/z50ii.sqlite`、`diagnostics.log`、`Documents/Z50II Connect`、`Caches/downloads`）并将 `ConnectionService` / `SettingsStore` 的 `@Published` 转发给 SwiftUI；启动一次自动连接（对应 Android `AppRoot.autoTried`）；`#if DEBUG` 内嵌模拟相机入口 `startDemoCameraAndConnect()`（`DemoPtpServer` 监听 127.0.0.1:15740，再走 `connectHotspot("127.0.0.1")`）
- `Sources/RootView.swift`：`disconnected / failed / preparing` 显示连接页，其余（含 `reconnecting`）显示主 4 Tab——与 Android `showConnect` 判定一致
- `Sources/ConnectView.swift`：两个入口卡（主推「相机 → 我的手机热点」，含折叠操作步骤原文；备用「相机 Wi-Fi → 我的手机」明确提示 iOS 不允许 App 代切 Wi-Fi、需在系统设置手动加入）、六步进度、扫描结果/手动 IP/「重连上次」、失败横幅（重试 + 连接医生）、上次成功记录、连接医生入口、工具栏日志入口、DEBUG 模拟相机卡片
- `Sources/MainTabView.swift`：4 Tab（即拍/浏览/锁定/设置）+ `ConnectionSummaryBar`（连接摘要；重连中显示第 N 次/倒计时/上次原因 + 立即重试/取消重连）
- `Sources/Placeholders.swift`：即拍/浏览/锁定占位页（说明对应 M3–M6）
- `Sources/SettingsScreen.swift`：深色主题、传输格式 ALL/JPEG/RAW、自动重连、连接后自动配对、导入之前已锁定、连接信息/配对/断开/连接医生、诊断日志开关与查看、存储与关于（文件位置/卸载提示/版本/忘记上次连接）
- `Sources/DiagnosticLogView.swift`、`Sources/ConnectionDoctorView.swift`：日志查看（复制/清空）、连接医生（检查项 + 打开本应用设置 + 复制诊断摘要）
- `Sources/Components.swift`、`Sources/FileStore.swift`、`Sources/Z50IIConnectApp.swift`

### 9.3 测试（`ios/Tests/AppCoreTests/`，23 条）

- `SettingsStoreTests`（3）：默认值与 Android 一致；setter 跨实例持久化；`rememberSuccess`/`forgetConnection`
- `AppDatabaseTests`（6）：7 张表 + `user_version=2`；各表列名与 Room schema 逐列一致；`transfer_tasks` 默认值；cameras upsert 排序；camera_objects 往返（可空列）；文件库重开持久化
- `DiagnosticLogTests`（3）：写入/尾部读取/清空；禁用不写；>300KB 滚动截断
- `NetworkUtilsTests`（4）：portOpen 对模拟相机 true / 关端口 false；本机接口过滤；连接医生检查与摘要格式
- `ConnectionServiceTests`（7）：完整六步连接 → 相机命名/存储卡/相机入库/rememberSuccess/自动配对（配对码 1472）；断开清理 + `tryAutoConnect` 重连；端口不可达在步骤 3 失败；握手拒绝在步骤 4 失败（SnapBridge 提示）；SESSION_ALREADY_OPEN 被客户端自动恢复；服务端强制断线 → `reconnecting(attempt=1, delay=1000)` → 自动重连成功；手动配对
- CI run `51521722678`：`swift test` 50/50 通过（PTPCore 27 + AppCore 23）；`app-simulator-build` 通过（XcodeGen 2.x + Xcode 16.x，未签名模拟器构建）

---

## 10. M3 交付记录（浏览：索引 / 缩略图 / 网格 / 预览）

> 提交：`91ba2ea`（M3 主体）→ `6dcd31f`（修正 IndexServiceTests 元组类型）；tag `ios-m3-browse`。CI run `51525732185`：`ptp-core-tests` + `app-simulator-build` 全绿。

### 10.1 新增/修改 `AppCore`（`ios/Sources/AppCore/`）

| 文件 | 对应 Android | 说明 |
| --- | --- | --- |
| `PtpScheduler.swift` | `ptp/PtpScheduler.kt` | 单 worker 优先级队列（priority 升序 + FIFO），`submit(priority:action:) -> ScheduledJob<T>`、`wait()`、`cancel()`；client 为 nil 抛 `PtpIOError("相机未连接")`；优先级常量 `priorityTransfer=0 / visibleThumb=1 / preview=2 / index=3 / protection=4 / livePoll=2` |
| `ThumbCache.swift` | `data/ThumbCache.kt` | 目录 `Caches/thumbs_v2`；key = `Sha256.hex("cameraKey\|storageId\|fingerprint").prefix(32)`；小图 `_s.jpg`、大图 `_l.jpg`；内存 LRU 512；总量 >450MB 裁剪到 360MB；`get / put / totalBytes / clear / delete`、`keyFor(...)` |
| `Models.swift` | `data/Entities.kt` + `ptp/IndexRepository.kt` 行模型 | `CameraObjectRecord`（`key / kindEnum / isVideo / isProtected / toMeta() / skeleton(...)`）、`HandleRef`、`IndexCounts`、`LockedBaselineRecord`、`LockedCardStateRecord`、`ImportLedgerRecord`、`TransferTaskRecord`（含 `progress / isTerminal`）、`LiveSeenRecord`、`nowMs()` |
| `AppDatabase+Daos.swift` | `data/Daos.kt` | 对齐全部 DAO 方法：objects（`objectsDescending / protectedObjects / objectHandles / countLoaded / unloadedRefs / insertSkeletons / deleteHandles / deleteCardObjects / updateObjectInfo / updateProtection / markImported / findObject×3 / counts`）、locked baseline/state、ledger、transfer tasks 全套（`insertTask` 返回 rowId 否则 -1、`task(id:)`、`runnableTasks / recentTasks / tasks(mode:) / findActiveOrCompleted / updateTaskProgress / updateTaskStatus / updateTaskStatusWithOffset / requeueTask / markTaskCompleted / updateDeleteResult / pendingCameraDeletes / cancelTask / deleteCancelledTasks / countPendingTasks / activeOrDoneFingerprints / countFailedTasks / resetInterruptedToQueued / failedTasks`）、live_seen 3 方法 |
| `IndexService.swift` | `ptp/IndexRepository.kt` | 订阅 `connection.$state`；connected 时 `runSync`：提交 `priorityIndex` 的 `getObjectHandles` → `insertSkeletons` / `onNewHandle`（仅当原有非空时对新增回调）→ `deleteHandles` → `unloadedRefs` 逐个 `getObjectInfo` → `updateObjectInfo`；消息文案与 Android 一致（「索引完成：N 个对象，读取信息 M 项（Xms）」）；`refresh()` |
| `ThumbService.swift` | `ptp/ThumbRepository.kt` | `keyOf / smallFile / largeFile / cachedSmall / cachedLarge`；single-flight Gate 去重；同一对象失败 ≥2 次拉黑；连接成功清 failures；调度优先级 `visibleThumb` / `preview` |
| `AppGraph.swift` | `AppGraph.kt` | 组装 `settings / db / log / connection / scheduler / thumbCache / index / thumbs`（M4 追加 `transfer`） |
| `AppDatabase.swift` | — | 内部辅助 `lock / handle / prepare / columnString / columnOptionalString` 由 private 改 internal 供扩展文件使用 |

### 10.2 App 层（`ios/App/Sources/`）

- 新建 `LibraryScreen.swift`：`BrowseFilter` 8 项多选逻辑；日期分组网格；同步条；「传完删原片」chip + 说明 alert；`ThumbCell`（缩略图异步加载 / 选择圈 / 锁角标 / 已导入 / 视频时长）；全屏 `PhotoPreviewOverlay`（`TabView` 分页左右滑、预览信息/状态/下载/重试/播放、`AVKit VideoPlayer` sheet）；`ThumbImageCache`；`formatBytes / formatDuration / statusLabel` 等格式化工具
- `AppModel.swift` 重写为基于 `AppGraph`：新增 `indexState / objects / counts / transferRuntime / transferSummary / transferTasks / lockedState` 与 `reloadObjects / activeTask(for:) / mediaURL(for:) / enqueueBrowse / enqueueLocked / retryTask / cancelTask / cancelAllPending / setQueuePaused / ensureServiceForTransfer / refreshLockedStatus / startLockedScan / resetLockedBaseline / setLockedPageVisible`；`init` 末尾调用 `graph.transfer.startLockedPolling()`
- `FileStore.swift`：新增 `documentsBase / relativePath(of:) / resolve(mediaUri:)`
- `Placeholders.swift`：移除 `LibraryScreen`（保留 `LiveScreen / LockedScreen` 占位）

### 10.3 测试（`ios/Tests/AppCoreTests/`）

- `PtpSchedulerTests`：优先级顺序 / 取消 / nil client
- `ThumbCacheTests`：key 生成与落盘 / 内存 LRU / 裁剪
- `IndexServiceTests`：120 对象全量加载、7 个受保护、handle 51/12/17 断言、`onNewHandle` 增量到 121、断开后状态
- `ThumbServiceTests`：small/large 落盘 JPEG（FF D8 头）、缓存命中、skeleton 返回 nil
- 踩坑：首次 CI run `51525298591` 中 `app-simulator-build` 已成功（证明 LibraryScreen/AppModel 编译通过），`ptp-core-tests` 仅因 `IndexServiceTests.makeGraph` 返回元组第二个元素误写为 `String`（应为 `UserDefaults`）失败 → `6dcd31f` 修复后 `51525732185` 全绿

### 10.4 遗留说明（已在 M4 处理）

- M3 期间 `AppGraph` 只组装到 `thumbs`；M4 在 `AppGraph.init` 增加 `partsDir / documentsBase / mediaRoot / enableDiscoveryFallback` 参数并追加 `transfer`，`IndexServiceTests / ThumbServiceTests` 的 `makeGraph` 已同步更新

---

## 11. M4 交付记录（传输：队列 / 续传 / 校验 / 落盘 / 台账 / 删除 / 锁定后台逻辑）

> 提交：`5d27862`；tag `ios-m4-transfer`。CI run `51526836107`：`ptp-core-tests` + `app-simulator-build` 全绿，`swift test` 65/65（PTPCore 27 + AppCore 38）。

### 11.1 新增/修改 `AppCore`（`ios/Sources/AppCore/`）

| 文件 | 对应 Android | 说明 |
| --- | --- | --- |
| `TransferModels.swift` | `MainViewModel` 的运行时状态 | `EnqueueResult(added, skipped, message)`、`TransferRuntimeState(running / waitingForCamera / activeTaskId / activeName / activeProgress / activeMode / message / paused / speedBytesPerSec / etaSeconds)`、`TransferSummary(runtime / pending / failed / completed)`、`LockedScanState(scanning / scanned / total / phase / lastResult / error)` |
| `MediaPublisher.swift` | `transfer/MediaPublisher.kt` | iOS 版落盘：`topDirectory(ext:)` 取 `MediaKinds.relativeDir` 第一段（`Pictures` / `Movies` / `Downloads`）；`publish(partFile:filename:ext:documentsBase:mediaRoot:nowMs:)` 先 copy 到隐藏 `.tmp` 再 `moveItem` 原子落盘，重名自动加 ` (1)`、` (2)`…；返回相对 `documentsBase` 的路径（如 `Z50II Connect/Pictures/DSC_0051.JPG`），替换 Android 的 MediaStore URI |
| `TransferManager.swift` | `transfer/TransferManager.kt`（核心） | `ObservableObject`，`@Published runtime / lockedState`；`enqueue(_:mode:)`：台账与 `activeOrDoneFingerprints` 去重、视频初始块 2MB 否则 1MB、优先级 live=100 / locked=30 / 其他 20、`deleteAfterTransfer` 按 mode 读对应设置；`cancelAllPending / cancelTask / retryTask / setQueuePaused / ensureWorker / runWorker / finishWorker / waitForCamera`；`performTask`：.part 偏移与 DB 对齐（截断未提交尾部）→ `ChunkPolicy` 自适应分块 + `getPartialObject` 流式写出 + `synchronize` fsync → 限速采样（350ms 平滑）→ 失败计次/退避，最多 `RetryPolicy.MAX_ATTEMPTS=5` → 校验 `MediaValidator`（大小+文件头+JPEG EOI）→ `Sha256.ofFile` → `MediaPublisher`（重试 2 次）→ `BEGIN IMMEDIATE` 事务写 `markTaskCompleted + upsertLedger + markImported` → RAW 用 `NefEmbeddedJpeg` 提取内嵌 JPEG 存为大预览缓存 → 删除 `.part`；`deleteAfterTransfer` 调 `deleteCameraOriginal`（`resolveDeleteHandle` 按文件名+大小核对会话级句柄，失效时重枚举；`DeviceBusy` 立即重试 2 次 + 最多 5 轮延迟 drain；其他 PTP 错误写 deleteError；链路错误保持 null 等重连后由 `drainPendingCameraDeletes` 补删） |
| `TransferManager+Locked.swift` | `transfer/TransferManager.kt`（Locked 区域） | 锁定后台逻辑（M5 复用）：`watchNewHandle / watchNewObject / setLockedPageVisible / startLockedScan(forceFullScan:) / refreshLockedStatus / resetLockedBaseline / startLockedPolling`（1.5s/3.5s 轮询，由 AppModel 显式启动，测试不自动启）/ `refreshAllProtectionStatus / planAndEnqueueLocked / scanLocked`（快速路径走本地缓存 + 少量最近项保护位复核；全盘扫描逐个 `GetObjectInfo` 并处理 `INVALID_OBJECT_HANDLE` 删行）/ `scheduleLockedHandleCheck / checkLockedHandle / refreshWatchedTargets / refreshObjectInfoLocked / refreshRecentProtection / processProtectedLocked / pollLockedChanges`，由 `scanLock/scanningLocked/scanQueue` 串行化 |
| `ConnectionService.swift` | — | 新增 `addEventListener(_:)` / `dispatchEvent(_:)`（保留原 `onEvent`），供传输层监听 `EVENT_OBJECT_INFO_CHANGED` |
| `AppGraph.swift` | `AppGraph.kt` | 构造参数改为 `init(settings:db:log:thumbCacheDir:partsDir:documentsBase:mediaRoot:enableDiscoveryFallback:)`；新增 `public let transfer: TransferManager`；`index.onNewHandle → transfer.watchNewHandle`；`conn.onConnected → transfer.resumePending()`；`onAppForeground()` → `transfer.resumePending()` |

### 11.2 App 层（`ios/App/Sources/AppModel.swift`）

- `AppGraph` 传入 `partsDir = Application Support/Z50IIConnect/transfer_parts`、`documentsBase = Documents`、`mediaRoot = Documents/Z50II Connect`
- 新增 `@Published transferRuntime / transferSummary / transferTasks / lockedState`（订阅 `graph.transfer.$runtime / $lockedState`，变化时 `reloadTransfer()`；`activeTaskId == nil` 时 `reloadObjects()`；锁定扫描结束 `reloadObjects()`）
- 方法：`reloadTransfer / enqueueBrowse / enqueueLocked / retryTask / cancelTask / cancelAllPending / setQueuePaused / ensureServiceForTransfer / refreshLockedStatus / startLockedScan / resetLockedBaseline / setLockedPageVisible`
- `init` 末尾调用 `graph.transfer.startLockedPolling()`

### 11.3 测试（`ios/Tests/AppCoreTests/TransferManagerTests.swift`，6 条）

| 用例 | 覆盖 |
| --- | --- |
| `testJpegEnqueueTransferVerifyPublishAndLedger` | 入队 DSC_0051.JPG（210000B）：初始块 1MB/优先级 20 → 完成 → 发布到 `Z50II Connect/Pictures/DSC_0051.JPG`（FF D8 FF 头）→ 台账 sha256/size/uri 与文件一致 → `camera_objects.imported=1` → `.part` 清理 → 重复入队 skipped=1 → 日志含「传输完成 DSC_0051.JPG」 |
| `testVideoTransferUsesMoviesDirectoryAndMultiChunk` | 模拟相机 `addPhoto("CLIP.MOV")` → 2.6MB 视频初始块 2MB → 落到 `Z50II Connect/Movies/CLIP.MOV`，长度与 ftyp 头一致 |
| `testDropMidChunkResumesFromDurableOffset` | `server.dropNextPartialAfterBytes = 800_000`：第一次 GetPartialObject 发 800KB 后断链 → 自动重连（`recoverFromCommandFailure` + 1s 退避）→ 从已落盘偏移续传 → `attempts >= 1`、最终 2_600_000 字节、文件 sha 与台账一致 |
| `testPauseBlocksEnqueueUntilResumed` | 暂停态入队不启动 worker（任务保持 QUEUED、runtime 文案「队列已暂停（已落盘进度保留）」）→ 恢复后完成 |
| `testDeleteAfterTransferRemovesCameraOriginal` | 开启 `deleteAfterBrowse` → 传完校验后删除相机原片：`deleteDone=true`、模拟相机句柄 51 消失、本地索引行被删、台账与已发布文件保留、日志含「已删除相机原片 DSC_0051.JPG」 |
| `testCancelAllPendingClearsQueue` | 暂停态入队 2 项 → `cancelAllPending()` 返回 2 且两任务均为 CANCELLED、pending=0 → 取消后同对象可再次入队并完成 |

### 11.4 与 Android 的差异（行为不变）

- 发布目标由 Android MediaStore 改为 App 沙盒 `Documents/Z50II Connect/<Pictures|Movies|Downloads>/`（Files App 可见）；台账 `mediaUri` 存相对 `Documents` 路径
- 无系统前台服务：`requestForegroundService` 仅写日志，传输只在前台进行（用户已确认可接受）
- `finishWorker` 结束后 80ms 再查一次 pending，消除「入队 vs worker 退出」竞态

### 11.5 踩坑 / 编译前自查

- Swift 5 的 `try?` 会拍平可选（返回 `T?` 而非 `T??`）：`guard let u = try? refreshObjectInfoLocked(...)` 直接得到非可选对象，不能写 `guard let updated = try?, let u = updated`
- `XCTAssertEqual(String, String?)` 类型不匹配：先 `XCTUnwrap` 台账 sha 再比较
- 测试里不要断言「入队后任务仍为 QUEUED」这类与后台 worker 竞态的即时状态（worker 可能在断言前已完成 210KB 小文件）

---

## 12. M5 交付记录（锁定：LockedScreen UI / 设置 / 测试）

> 提交：`44be049`；tag `ios-m5-locked`。CI run `51528029380`：`ptp-core-tests` + `app-simulator-build` 全绿，`swift test` 71/71（PTPCore 27 + AppCore 44）。

### 12.1 新增/修改文件

| 文件 | 对应 Android | 说明 |
| --- | --- | --- |
| `ios/App/Sources/LockedScreen.swift`（新建） | `ui/LockedScreen.kt` | SwiftUI 锁定页完整移植：生命周期 `onAppear → model.setLockedPageVisible(true)` / `onDisappear → false`；`CardBox` 卡片容器；顶部「锁定内容」标题 + `ConnectionSummaryBar` |
| 同上：摘要卡 | 同上 | 锁图标 + 「锁定 N 项」+ 「照片 a · 视频 b · 待处理 c · 已导入 d」；队列状态行（暂停 / 等待相机重连 / 正在传输：name xx%（剩 N 项））；主按钮「下载锁定内容」（橙色渐变，扫描中显示 ProgressView + 进度条 + phase（已扫/总数），未连接或扫描中禁用）；副按钮「刷新锁定」；失败任务存在时显示红色「重试 (n)」→ 逐个 `model.retryTask(id)`；`locked.lastResult`（绿）/ `locked.error`（红）文案 |
| 同上：锁定设置（可折叠） | 同上 | 折叠态显示「监听开/关 · 传完删除开/关」；展开：`导入旧锁定` Toggle、`增量监听` Toggle、`传完删原片` chip、`重置基线` 按钮（扫描中禁用）→ 确认弹窗（文案与 Android 一致，确认调用 `model.resetLockedBaseline()`）；每项带 `info.circle` 说明弹窗（下载/刷新锁定/导入旧锁定/增量监听/传完删原片/重置基线） |
| 同上：`LockedRow` | 同上 | 56×56 缩略图（`ThumbImageCache` + `model.thumbs.cachedSmall/smallFile`，失败回落占位图标，视频显示「视频」角标）；文件名 / `EXT · 大小 · 时长 · 日期`；状态行：已导入（含 已导入并删除相机原片 / 删除失败：原因 / 等待删除相机原片，绿或红）/ 已完成 / `statusLabel · 进度%`（失败红、其他橙）/ 未导入；尾部动作：视频已导入→「播放」（AVKit `VideoPlayer` sheet，同 LibraryScreen 模式）/ 失败→「重试」/ 进行中→无 / 未导入→「下载」（未连接或未加载信息禁用）；整行点击打开 `PhotoPreviewOverlay(lockedMode: true, deleteAfter: settings.deleteAfterLocked)` |
| 同上：弹窗统一 | — | 单个 `.alert(item: $activeAlert)` 枚举（`.reset` / `.info(LockedInfo)`），避免同一视图挂多个 `.alert` 的兼容性风险 |
| `ios/App/Sources/AppModel.swift` | `ui/MainViewModel.kt`（locked 区域） | 新增 `@Published protectedObjects`（`reloadObjects()` 同时从 `db.protectedObjects(cameraKey:)` 加载，无相机时清空）；新增 `setImportPreviouslyLocked / setLockedWatchEnabled / setDeleteAfterLocked`（前两者写日志，文案同 Android 提示）；`startLockedScan()` 追加 `graph.transfer.requestServiceIfNeeded()` |
| `ios/App/Sources/Placeholders.swift` | — | 移除 `LockedScreen` 占位（仅保留 `LiveScreen` 占位，M6 时整文件删除） |

> 锁定后台逻辑（基线/计划/刷新/增量监听/事件处理）已在 M4 的 `TransferManager+Locked.swift` 完成并在 M4 测试中被 `LockedTests` 覆盖，本阶段仅做 UI 与 ViewModel 接线。

### 12.2 测试（`ios/Tests/AppCoreTests/LockedTests.swift`，6 条）

| 用例 | 覆盖 |
| --- | --- |
| `testFullScanRecordsBaselineAndSkipsOldLocked` | 默认「导入旧锁定」关：`startLockedScan(forceFullScan: true)` 全盘核对 120 对象 → `lastResult` 含「记为基线」；`baselineCountAll=7`、卡片 `locked_state.initialized=true`、无任务入队（暂停态）；扫描结束自动 `lockedWatchEnabled=true`；再次点击走快速路径 → 「没有新的待下载锁定内容」且仍 0 任务 |
| `testImportOldLockedEnqueuesAllProtected` | 打开「导入旧锁定」+ 全盘扫描：入队 7 项（handle 17/34/51/68/85/102/119），mode=LOCKED、priority=30、状态 QUEUED、未 armed 删除；不记录基线（`baselineCountAll=0`）；恢复队列后 7 项全部 COMPLETED |
| `testLockEventAutoEnqueuesNewlyLockedPhoto` | 基线 7 项后模拟新拍未锁定照片 handle 121（`DSC_0121.JPG`，210000B，索引加载 protection=0）→ 相机端 `setProtected(true)` + 推送 `0x4007 ObjectInfoChanged` → `checkLockedHandle` 发现 `wasProtected=false → true` → `processProtectedLocked` 自动入队 1 项（LIVE 无关；mode=LOCKED、priority=30、QUEUED），DB 保护位更新为 1，`lastResult` 含「发现新锁定内容」 |
| `testRefreshLockedStatusUpdatesProtectionFromCamera` | `refreshLockedStatus()` 全量刷新：相机端取消 51 的锁定、锁定 handle 1 → 本地 51 变为未锁定、1 变为锁定、受保护仍 7 项；`lastResult` 含「锁定状态已刷新」「锁定 7 项」；不产生任何下载任务 |
| `testResetLockedBaselineClearsState` | 建基线后 `resetLockedBaseline()`：`lastResult` 含「已重置锁定基线」、`baselineCountAll=0`、`locked_state` 记录删除；不产生任务、不删除相机原片（51 仍在） |
| `testLockedModeTransferAndDeleteArmed` | `deleteAfterLocked=true` 下以 LOCKED 模式入队受保护 JPEG 51：priority=30、mode=LOCKED、deleteAfterTransfer=true → 完成并 `deleteDone=true`、`deleteError=nil`、`mediaUri=Z50II Connect/Pictures/DSC_0051.JPG`、相机句柄 51 消失、台账保留、日志含「已删除相机原片 DSC_0051.JPG」 |

### 12.3 踩坑 / 编译前自查

- SwiftUI 同一视图挂多个 `.alert` 在旧系统上只有最后一个生效 → 统一为单个 `.alert(item: $activeAlert)` 枚举，`.reset` 用 `primaryButton: .destructive / secondaryButton: .cancel`，`.info` 用默认按钮
- `@ViewBuilder let content` 的成员自动合成初始化器对 result builder 支持不稳 → `CardBox` 手写 `init(padding: CGFloat = 0, @ViewBuilder content: @escaping () -> Content)`，并把 `padding` 应用到卡片内部（摘要卡内容自带 `.padding(16)`、设置卡用 `CardBox(padding: 14)`）
- `CardBox` 原为 `private`（文件级私有），M6 `LiveScreen.swift` 复用改为 internal
- 测试中「新锁定」采用与真机一致的顺序（先未锁定进入索引 → 相机端加锁 → 推 `0x4007` 事件），若索引已把行写成 protected=1，则 `wasProtected=true` 不会触发自动入队（与 Android 行为一致，依赖事件到达时本地仍是旧保护位）

---

## 13. M6 交付记录（即拍即传：LiveCaptureEngine / LiveScreen / 测试）

> 提交：`bbc8c78`（代码）；tag `ios-m6-live`（打在 `bbc8c78`）。后续修复：`11d4983`（AppCore 编译签名）、`f6678a2`（LiveTests 断言对齐）。最终 CI run `51531700682`：`ptp-core-tests` + `app-simulator-build` + `app-unsigned-ipa` 全绿，`swift test` 75/75（PTPCore 27 + AppCore 48）。
>
> 备注：`bbc8c78` 首次触发的 CI run `51528645047` 因后续推送触发 `concurrency.cancel-in-progress` 被取消，未单独跑完；M6 与 M7 由同一最终 run 验证。原占位文案误写「实时取景/快门」，Android 的 `LiveScreen` 实际是「即拍即传」，iOS 按 Android 实现。

### 13.1 新增/修改文件

| 文件 | 对应 Android | 说明 |
| --- | --- | --- |
| `ios/Sources/AppCore/LiveCaptureEngine.swift`（新建） | `transfer/LiveCaptureEngine.kt` | `LiveState`（active/paused/baselineCount/detected/lastDetectedName/lastMessage）+ `LiveCaptureEngine: ObservableObject`（`@Published state`、`currentState` 读锁内 storedState）。`enable()` 写入设置并记录日志（`liveModeEnabled=true`）；`resumeIfEnabled()` 仅在设置开启且已连接时启动并保留既有基线；`disable()` 写回设置、停轮询并记录「即拍即传已关闭（累计发现 n 张新照片）」。用 generation 整数令牌替代 coroutine cancel 判定活跃代。三路发现来源：① `connection.addEventListener` 收到 `0x4002` / `0xC101` / `0x400D`；② `getNikonEventQueue` 轮询（设备支持 `Ptp.OP_NIKON_GET_EVENT` 时）；③ `getObjectHandles` diff 每 2.2s 兜底。`ensureBaseline` 依据 fresh / 既有 `live_seen` 决定重建或恢复并置 `baselineReady`、日志「即拍即传基线完成：N 个对象（fresh=…）」/「即拍即传恢复既有基线（未重建）」。`processCandidate`：`insertSkeletons(handles:[handle])` → `getObjectInfo` → `updateObjectInfo` → `insertLiveSeen`（先标记已见再入队，防三路重复）→ 视频或 `transferFormat.accepts(.image, ext)` 的照片 `transfer.enqueue([obj], mode: ObjectKeys.modeLive)`，否则文案「不符合当前照片格式，未自动传输」；`lastMessage`/日志文案同 Android。 |
| `ios/App/Sources/LiveScreen.swift`（新建） | `ui/LiveScreen.kt` | 即拍即传页：状态点+标题、hero 卡（状态文案 / 渐变「开启即拍即传」或描边「关闭即拍即传」）、传完删原片 chip（保存/删除说明 + info 弹窗）、「照片 <format> · 视频」、基线/发现/待传 `StatBox` 三格、最近发现、`lastMessage`、未连接提示（iOS 文案「保持 App 在前台…」）、运行中/等待相机文案、即拍记录前 2 条 + 全部/收起切换；`LiveTaskRow` 带重试/进度/删除说明；`ConnectionSummaryBar` 置顶。 |
| `ios/Sources/AppCore/AppGraph.swift` | `AppGraph.kt` | 新增 `public let live: LiveCaptureEngine`；`onConnected` 中 `if settings.current.liveModeEnabled { self?.live.resumeIfEnabled() }`；`onAppForeground()` 同样处理（回前台恢复）。 |
| `ios/App/Sources/AppModel.swift` | `ui/MainViewModel.kt`（live 区域） | 新增 `@Published liveState`（订阅 `graph.live.$state`）、init 末尾 `graph.live.resumeIfEnabled()`；`disconnect()` 若 live active 先 `graph.live.disable()`；新增 `onAppForeground()`、`enableLive()`、`disableLive()`、`setDeleteAfterLive(_:)`；`enableLive()` 追加 `graph.transfer.requestServiceIfNeeded()`。 |
| `ios/App/Sources/Z50IIConnectApp.swift` | MainActivity 生命周期 | 加 `@Environment(\.scenePhase)` + `.onChange(of: scenePhase)`，回到 `.active` 时 `model.onAppForeground()`（iOS 无后台服务，只在前台恢复即拍监听）。 |
| `ios/App/Sources/Placeholders.swift`（删除） | — | 所有页面均已实现，删除最后一个 `LiveScreen` 占位。 |

### 13.2 测试（`ios/Tests/AppCoreTests/LiveTests.swift`，4 条）

| 用例 | 覆盖 |
| --- | --- |
| `testEnableBuildsBaselineThenDisableStopsEngine` | `enable()` → 基线 120 个对象写入 `live_seen`、`lastMessage` 为「监听中：现有 120 个对象已设为基线，新拍的照片会自动传入」、日志「即拍即传基线完成：120 个对象（fresh=true）」；`disable()` 后新拍（`simulateCapture(JPG)`）+ 等 2.8s 仍忽略：无新 `live_seen`、0 个 LIVE 任务、`detected=0`、日志「即拍即传已关闭（累计发现 0 张新照片）」 |
| `testEventSocketCaptureEnqueuedLiveAndTransferred` | `simulateCapture(JPG)` handle=121 → 事件 socket 触发：`detected=1`、`lastDetectedName=DSC_0121.JPG`、任务 mode=LIVE / priority=100 / total=210000 / `mediaUri=Z50II Connect/Pictures/DSC_0121.JPG` 已完成；`live_seen=121` 且含 121；日志含「即拍即传发现新对象 handle=121 DSC_0121.JPG」「传输完成 DSC_0121.JPG」 |
| `testFormatFilterAppliesToLivePhotos` | `transferFormat=.raw`：JPG（121）检测到但不入队（`lastMessage=新照片 DSC_0121.JPG 不符合当前照片格式，未自动传输`）；NEF（122，680000B）入队并完成（LIVE/priority 100），落盘 `Z50II Connect/Download/DSC_0122.NEF` |
| `testResumeKeepsBaselineAndHandlesDiffPicksUpCapture` | 建基线后 `disable()`，期间相机 `addPhoto(JPG)` 121；设置 `liveModeEnabled=true` + `resumeIfEnabled()` 走「句柄 diff」兜底发现并入队、日志含「即拍即传恢复既有基线（未重建）」、任务完成后 `mediaUri=Z50II Connect/Pictures/DSC_0121.JPG` |

### 13.3 踩坑 / 修复

- `LiveCaptureEngine.swift:406` 误写 `try db.insertSkeletons([CameraObjectRecord.skeleton(cameraKey:storageId:handle:now:)])`，实际 DAO 签名是 `insertSkeletons(cameraKey:storageId:handles:[Int],now:)` → `11d4983` 改为 `try db.insertSkeletons(cameraKey: cameraKey, storageId: storageId, handles: [handle], now: now)`（`CameraObjectRecord.skeleton` 未被使用）。
- 测试断言对齐（`f6678a2`）：① Android/iOS 的即拍入队只更新 `state.lastMessage`，不写「已自动入队」日志 → 改为断言「传输完成 DSC_0121.JPG」；② RAW 落盘目录是 `Z50II Connect/Download/…`（`MediaPublisher.topDirectory` 取 `MediaKinds.relativeDir` 首段，RAW 分支为 `Download/Z50II Connect/RAW`），不是 `Pictures` —— 同步修正设置页存储说明文案。
- iOS 无 Android 前台服务：即拍只在 App 前台运行（`scenePhase == .active` 恢复），切后台/锁屏断连属预期限制；Nikon 事件轮询与句柄 diff 是前台内的兜底。

---

## 14. M7 交付记录（收尾：队列子页 / 设置补全 / 诊断 / 未签名 IPA + 体积）

> 提交：`4f76489`（M7 主体 + CI 未签名 IPA job），修正 `11d4983` / `f6678a2`；tag `ios-m7-final`（打在 `f6678a2`）。CI run `51531700682`：3 个 job 全绿（`PTPCore + AppCore tests (macOS)` 75/75、`App simulator build`、`Unsigned IPA`）。GitHub Release `ios-m7-final` 已发布，附件 `Z50IIConnect-unsigned.ipa` + `size-report.md`。

### 14.1 新增/修改文件

| 文件 | 对应 Android | 说明 |
| --- | --- | --- |
| `ios/App/Sources/QueueSheetView.swift`（新建） | `ui/AppRoot.kt`（MiniTransferBar/QueueSheet）、`ui/Components.kt`（速度/ETA 格式化） | ① 格式化助手（internal 可被 SettingsScreen 复用）：`formatSpeed`、`formatEta`、`queueModeLabel`（VIDEO 且非 LIVE →「视频下载」；LIVE→「即拍即传」；LOCKED→「锁定」；否则「浏览下载」）、`deleteAfterNote`（已保存 · 已删除相机原片 / 已保存手机；删除相机原片失败：… / 已保存手机 · 等待删除相机原片）。② `QueueTaskRowView`：文件名、`EXT · 大小 · mode`、状态 pill、进行中进度条 + `pct% · committed / total · 重试 n/5` + 上次中断、FAILED 红色错误 + 「重试」、进行中「取消」、完成后删除说明。③ `MiniTransferBar`：`running` 显示进度条+速度+ETA、`paused`「传输已暂停 · n 项待传」、`waitingForCamera`「等待相机重连 · n 项待传，队列已保留」、否则「传输队列 · n 项待传（· n 项失败）」+「查看 ↑」，点击 `model.showQueueSheet = true`。④ `QueueSheetView`：`.large` sheet，头部标题+副标题（暂停/等待相机/正在传输/统计）、「暂停/继续」「全部取消」「关闭」、`ForEach(model.transferTasks)` 列表、空态文案，`.onAppear { model.reloadTransfer() }`。⑤ `TransferQueueInsetModifier` / `View.transferQueueInset()`：`.safeAreaInset(edge: .bottom)` 放 MiniTransferBar（条件同 Android `running || waitingForCamera || paused || pending > 0`）+ `.sheet(isPresented: Binding(model.showQueueSheet))` 呈现 QueueSheetView。 |
| `ios/App/Sources/MainTabView.swift` | `ui/AppRoot.kt`（Scaffold 底栏 / PairingBanner） | `TabView` 统一挂 `.transferQueueInset()`（单点呈现 sheet，避免每个 Tab 各挂一份）；重写 `ConnectionSummaryBar` 为 `VStack{ connectionCard; pairingBanner }`：重连卡（ProgressView、第 n 次尝试/延迟秒、上次中断原因、「立即重试」「取消重连」）、已连接卡（相机名 · host、卡剩余/总容量），并新增 `PairingBanner`（`model.pairing.running/done/error` 时显示，运行中 ProgressView、完成绿/错误红、错误「重试」、非运行「关闭」→ `clearPairingState()`）。 |
| `ios/App/Sources/SettingsScreen.swift`（重写） | `ui/SettingsScreen.kt` | 保持 M2 的 Form 结构并补齐：**传输队列区**（状态 Pill 已暂停/等待相机/传输中/排队 n/空闲；待传/失败/已完成三格 MiniStat；运行中进度条+`pct% · 速度 · 剩余 ETA · message`；暂停/继续（`setQueuePaused(!settings.queuePaused)`，文案「继续传输（从断点续传）」/「暂停队列（保留断点）」/「暂停队列」）；失败「重试 (n)」→ `retryAllFailed()`；「全部取消」→ `cancelAllPending()`；最近 2 条 `QueueTaskRowView` + 「全部 (N) →」/「队列 →」→ `showQueueSheet = true`）；**传输偏好**（格式 Picker、导入旧锁定、自动重连、自动配对 Toggle）；**缓存与存储**（缩略图缓存 `formatBytes(model.thumbCacheBytes) / 约 450 MB` + 「清理」→ `clearThumbCache()`；footer 按实际落盘目录：JPEG/HEIF → `Pictures/Z50II Connect`，NEF 及其他 → `Download/Z50II Connect`，视频 → `Movies/Z50II Connect`）；**连接**（已连接信息/上次成功/断开/忘记上次连接 + 配对卡：说明、已配对状态、各状态提示、按钮文案「配对相机」/「重新配对相机」/「正在配对…若相机弹出确认请按 OK / J」、未连接或运行中禁用、未连接提示、连接医生）；**诊断**（记录开关、复制诊断摘要 `UIPasteboard.general.string = doctorSummaryText()` 并显示「已复制诊断摘要」、查看日志、清空日志 `clearDiagnosticsLog()`）；**存储与关于**（iOS 保存位置说明、前台限制说明、版本号）。`.onAppear` 刷新队列与缩略图缓存体积。 |
| `ios/App/Sources/AppModel.swift` | `ui/MainViewModel.kt` / `ui/SettingsScreen.kt` 辅助 | 新增 `@Published showQueueSheet`、`@Published thumbCacheBytes`；`retryAllFailed()`（`database.failedTasks(limit: 30)` 逐个 `transfer.retryTask(id:)`）、`reloadThumbCacheBytes()`（dbQueue 上取 `graph.thumbCache.totalBytes()` 回主线程赋值）、`clearThumbCache()`（清缓存+日志「已清理缩略图缓存」+ reload）、`doctorSummaryText()`（`ConnectionDoctorCore.inspect` + `summary(checks:extra: log.readTail(maxLines: 80))`）、`clearDiagnosticsLog()`（`graph.log.clear()`）。 |
| `.github/workflows/ios.yml` | — | 新增第三个 job `app-unsigned-ipa`：XcodeGen 生成工程 → `xcodebuild -configuration Release -destination 'generic/platform=iOS' -archivePath $RUNNER_TEMP/Z50IIConnect.xcarchive CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO archive` → 拷贝 `Z50IIConnect.app` 到 `Payload/` 后 `zip -qry Z50IIConnect-unsigned.ipa Payload` → 生成 `build/size-report.md`（`du -sh .app`、主程序 `ls -lh`、顶层目录、IPA 大小、KiB 汇总）写入 `$GITHUB_STEP_SUMMARY` → `actions/upload-artifact@v4` 上传 `Z50IIConnect-unsigned.ipa` + `size-report.md`（保留 30 天）。 |

> 与 Android 的 UI 差异：Android 设置页/队列页使用 Compose 自定义卡片，iOS 采用 SwiftUI `Form` + 自绘卡片（`QueueTaskRowView`/`MiniStat`/`CardBox`），信息项一一对应、文案对齐；连接摘要条把 Android 的 `ReconnectBanner` + `PairingBanner` + 存储卡摘要合并为同一张置顶卡片。原有 `DiagnosticLogView` 已有复制/清空按钮，`ConnectionDoctorView` 已有复制诊断摘要，设置页新增的快捷按钮复用同一套 `doctorSummaryText()`。

### 14.2 未签名 IPA 与体积（CI run `51531700682`，commit `f6678a2`）

| 指标 | 数值 |
| --- | --- |
| `.app` bundle（未压缩，`du -sh`） | 1.8 MB（1800 KiB） |
| 主可执行文件 `Z50IIConnect` | 1.7 MB（arm64 Release 构建，零第三方依赖，系统框架由 iOS 提供） |
| `Z50IIConnect-unsigned.ipa`（zip 压缩） | 757 KB（760 KiB，775,293 字节） |
| 顶层内容 | `Z50IIConnect`（1.8M）、`Info.plist`（4K）、`PkgInfo`（4K），无资源包/无动态库 |

- 获取方式 A（GitHub Release，推荐）：<https://github.com/NameLiHua/Z50II-Connect/releases/tag/ios-m7-final> 附件 `Z50IIConnect-unsigned.ipa`、`size-report.md`；本地副本在 `dist/ios/`（已加入交付目录，未入库）。
- 获取方式 B（Actions artifact）：仓库 Actions → 对应 `iOS CI` run → Artifacts → `Z50IIConnect-unsigned-ipa`（保留 30 天）。
- 获取方式 C：本地 `dist/ios/Z50IIConnect-unsigned.ipa`。
- IPA 未签名，需在 macOS 上用 Xcode 自签（或 AltStore / Sideloadly 等工具 + 免费 Apple ID）才能装到真机；无付费开发者账号无法做应用内「手机连相机 Wi-Fi」（`NEHotspotConfiguration` 需要 Hotspot Configuration capability/付费账号），iOS 版主打「相机连手机热点」拓扑（与 Android 主推一致），AP 入口仅保留/后续不做主打。
- 体积说明：Android APK 含 Compose/Coil 等依赖通常数 MB；iOS 版零第三方依赖且 SwiftUI/AVKit/SQLite 均由系统提供，故仅 1.8 MB。若后续引入资源/第三方库体积会变化，以 CI `size-report.md` 为准。

### 14.3 测试与 CI

- `swift test --package-path ios`：75/75 全部通过（PTPCore 27 + AppCore 48：M2 23 + M3 9 + M4 6 + M5 6 + M6 4）；总耗时约 63s。
- `app-simulator-build`：XcodeGen + `xcodebuild -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build` 通过（验证 App target 中 M6/M7 新文件全部编译通过，含 `QueueSheetView.swift`、重写的 `MainTabView`/`SettingsScreen`）。
- `app-unsigned-ipa`：Release archive（无签名）通过并成功打包上传。
- CI 历史：`51529239372`（`4f76489`，3 job 全失败，根因 `LiveCaptureEngine.swift:406` 签名错误）→ `51529919756`（`11d4983`，App 构建 + 未签名 IPA 绿，测试 75 条中 2 条失败：LiveTests 日志/RAW 路径断言）→ `51531700682`（`f6678a2`，三 job 全绿）。

### 14.4 遗留限制（M8 真机前）

- 无 iPhone 真机 / 无付费 Apple 开发者账号：未做真机安装与 12 条冒烟；所有验证来自 SwiftPM 测试（含 `DemoPtpServer` 模拟相机）+ 模拟器编译 + 未签名 Release archive。
- iOS 仅前台传输：切后台/锁屏连接断开，回前台自动恢复重连并从断点续传；无 Android 前台服务对应物，`LiveCaptureEngine` 仅在 `scenePhase == .active` 时运行。
- 「手机连相机 Wi-Fi」拓扑入口存在但未作为主打、真机未验证（需要 Hotspot Configuration 权限/开发者账号），主推「相机连手机热点」。
- 文件保存位置为 App 沙盒 `Documents/Z50II Connect/{Pictures,Movies,Download}`，通过「文件」App → 我的 iPhone → Z50II Connect 可见；卸载 App 会一并删除该目录（iOS 机制，不同于 Android 公共相册），设置页已提示。
- 删除相机原片、锁定增量监听、即拍即传均依赖真实 Z50II 的 PTP 行为，模拟相机已覆盖主流程，真机差异需 M8 验证。

### 14.5 踩坑 / 备注

- `safeAreaInset` + `.sheet` 挂在 `TabView` 根节点（而非每个 Tab 子页）避免重复 sheet 与隐藏 Tab 绑定状态问题；`MiniTransferBar` 在设置页也会出现（与 Android Scaffold 一致），设置页本身也有队列卡，属预期冗余。
- iOS `Form` 内自定义卡片用 `VStack` 直接作为 Section 内容行，不再嵌套 `List`；`QueueTaskRowView` 复用 `formatBytes`/`statusLabel`（LibraryScreen.swift，internal）。
- `TransferTaskRecord.progress` 为计算属性 `Double`（`committedOffset/totalBytes`），`TransferRuntimeState.activeProgress` 也是 `Double`，`ProgressView(value:)` 需 clamp 到 0...1。
- 未签名 archive 在 `generic/platform=iOS` + `CODE_SIGNING_ALLOWED=NO` 下可正常产出 `.xcarchive`（`Products/Applications/Z50IIConnect.app`），直接 zip `Payload/` 即标准 ipa 结构（无 `_CodeSignature`）；上传 artifact 用 `if-no-files-found: error` 防静默缺失。
- RAW 文件（NEF）落盘在 `Download/Z50II Connect` 而非 `Pictures`，与 `MediaKinds.relativeDir` 对齐；设置页文案已按实际目录修正（`f6678a2`）。