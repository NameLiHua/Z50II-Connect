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

- `on: push(branches: [ios], paths: ios/**, .github/workflows/ios.yml)` + `workflow_dispatch`
- job `ptp-core-tests`：`runs-on: macos-15`；`swift --version`；`swift test --package-path ios`
- 后续 M2 追加 `xcodegen` + `xcodebuild build/test -destination 'platform=iOS Simulator,name=iPhone 16'` 与未签名 archive → IPA artifact + 体积上报

---

## 7. 实施进度台账

| 里程碑 | 内容 | 状态 |
| --- | --- | --- |
| M0 | 方案 + 功能总表 | ✅ 已完成（`docs/ios-migration-plan.md`） |
| M1 | `PTPCore` Swift 包 + 22 条 XCTest + 模拟相机端到端 + CI | ✅ 已完成：CI `macos-15-intel` 27/27 通过（22 条移植 + 5 条端到端） |
| M2 | App 骨架 + SQLite 7 表 + 连接页/六步/发现/重连/配对/诊断 + 模拟器模拟相机入口 | ⬜ 待开始 |
| M3 | 浏览（索引/缩略图/网格/筛选/日期/多选/预览/NEF/视频） | ⬜ |
| M4 | 传输（队列/分块/续传/校验/落盘 Files/台账/暂停/速度/删除/补删） | ⬜ |
| M5 | 锁定（Planner/基线/监听/实时刷新/刷新锁定/观察名单/UI） | ⬜ |
| M6 | 即拍（基线/三路发现/过滤/优先级/补传/记录/UI） | ⬜ |
| M7 | 收尾（设置/主题/队列子页/诊断/未签名 IPA + 体积） | ⬜ |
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