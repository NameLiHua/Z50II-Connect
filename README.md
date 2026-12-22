# Z50II Connect

针对尼康 Z50II 的 Android 原生直连工具（Kotlin + Jetpack Compose，Android 10+）：手机通过 Wi‑Fi 与相机 PTP/IP 直连，**浏览相机照片、可靠地传回原图**，支持三种模式：查看并传输、传输锁定内容（含「是否导入之前锁定的图片」设置）、即拍即传。全部在手机本地完成，不需要账号、云端或第二台手机。

> 非尼康官方应用。默认只读、不改锁定状态；仅在你显式开启并确认「传完删除相机原片」后，才会在文件成功导入并校验后删除对应相机原片（删除不可恢复）。

## 立即交付物

| 交付物 | 位置 |
| --- | --- |
| V1 流畅浏览版 APK（versionCode 1，`1.0.0-v1`） | `deliverables/apk/z50ii-connect-1.0.0-v1-debug.apk` |
| V2 稳定传图 + 锁定模式版 APK（versionCode 2，`1.0.0-v2`） | `deliverables/apk/z50ii-connect-1.0.0-v2-debug.apk` |
| V2.5 视频传输版 APK（versionCode 3，`1.0.0-v2.5`） | `deliverables/apk/z50ii-connect-1.0.0-v2.5-debug.apk` |
| V3 即拍即传 + 打磨版 APK（versionCode 4，`1.0.0-v3`） | `deliverables/apk/z50ii-connect-1.0.0-v3-debug.apk` |
| 第 0 轮基线与开源参考记录 | `docs/baseline.md` |
| 版本说明与各版已知限制 | `docs/versions.md` |
| 测试记录 + 真机验收清单 | `docs/testing.md` |
| 使用、权限、排障说明 | `docs/usage-and-troubleshooting.md` |

**安装提示**：四个 APK 同为 `com.z50iiconnect.app`，版本码依次递增，可直接向后升级并保留应用内数据；不支持降级（需先卸载）；它们不能在同一台手机上并存。四版均为 **debug 签名**，适合自用安装测试。

**请先装 `v3` 走一遍连接和传输**；若想按版对比，也可从 `v1` 按顺序升到 `v3`。遇到问题把 设置 →「复制诊断摘要」的内容发回来即可定位。四版默认使用白色主题，可随时切换深色；浏览/锁定预览支持左右滑动切换；浏览、锁定、视频、即拍页各有独立的「传完删除相机原片」开关（默认关闭，开启前弹窗确认）。

## 三个一等目标是怎么落实的

### 1. 连接易用（此前 NikonLink 怎么都连不上）

- 只给两个通俗入口：**相机连我的手机热点（推荐）** / **手机连相机 Wi‑Fi（兜底）**；每张卡片只显示该路径的三步人话操作和对应按钮。
- 六步状态卡片：手机网络已就绪 → 发现相机地址 → 15740 端口可达 → PTP/IP 握手 → 打开 PTP 会话 → 读取相机与存储卡；每步有超时、失败显示停在哪一步、原因和下一步。
- 热点模式：一键打开系统热点设置；回 App 扫描时先试上次成功 IP，再并发探测本机所有私有 `/24` 的 15740；支持手动填 IP。相机热点模式：`WifiNetworkSpecifier` 加入并绑定相机网络，取网关/DHCP DNS 连接。
- 记住上次成功热点地址，冷启动自动尝试（可在设置关闭）；「连接医生」检查 VPN、Wi‑Fi、本机私有网段、当前 SSID、SnapBridge 占用、通知权限、电池优化并给跳转按钮；可一键复制脱敏诊断摘要。

### 2. 浏览流畅（不整卡拉原图）

- **Room 持久索引**：连接后先取句柄列表立即出网格，后台逐项补齐 `GetObjectInfo`，顶部进度条显示进度，不挡操作；重连/重启先显示本地缓存。
- **两级缩略图 + 磁盘 LRU**：网格小图先 `GetThumb`（回退 `0x90C4`）；预览大图先 `0x90C4`（约 1600×1200，回退 `GetThumb`）；同一对象 single-flight；按内容指纹缓存到 `cacheDir/thumbs_v2`，约 450 MB 上限自动淘汰最旧；同一连接连续失败 2 次的对象本会话跳过，不拖垮网格。
- **单通道优先级调度**：传输分块（不可打断）> 可见缩略图 > 预览 > 后台索引/保护位检查；传输分块 1–4 MiB 自适应，块间让路给可见项。
- 网格 `LazyVerticalGrid` 稳定 key、筛选按 `MediaKinds` 大小写无关判断；长按多选批量下载；大图预览显示格式、大小、尺寸、拍摄时间、是否已锁定/已导入，并可在当前筛选结果内左右滑动切换上一张/下一张；锁定列表条目点开也可预览与滑动。

### 3. 传输可靠稳定（相机休眠、网络抖动、进程被回收都有兜底）

- **连接与传输解耦**：`ConnectionManager` 自动重连不设上限（退避 1/2/4/8/15 秒），顶部横幅显示第几次重连并说明队列/进度保留；`TransferManager` 不把断线当失败。
- **分块断点续传事务化**：每块写完 `fsync` 并持久化 `committedOffset`/`chunkBytes`/`attempts`；异常时以文件截断到已提交偏移为准；`GetPartialObject` 续传；初始 1 MiB（视频 2 MiB），连续 3 次成功倍增到最高 4 MiB，失败减半到最低 64 KiB。
- **失败隔离**：单任务最多重试 5 次后标 `FAILED`，其他任务继续；可单独重试或重试全部失败。
- **完成后校验与发布**：大小 + 文件头（JPEG 还查 EOI）→ 流式 SHA-256 → MediaStore `IS_PENDING` 发布 → 事务内标记完成 + 写入导入台账（内容指纹）→ 删分片；不会留下可见半截照片，不会重复保存。
- **可选传完删除**：浏览、锁定、视频、即拍页各自独立的「传完删除相机原片」开关（默认关）；开启必须弹窗确认。只有传输完成、校验通过、媒体库发布与台账事务全部成功后才会 `DeleteObject`；受保护照片先清保护再删；失败/未传完不删；断线/进程重启后未完成的删除按文件名+大小重新核对对象句柄再补删。设置与主题均持久化。
- **后台与进程回收**：`TransferService` 前台服务（`connectedDevice`、`START_STICKY`、持续进度通知）承载连接/队列/锁定监听/即拍；`RecoveryWorker` 每 15 分钟检查并在有待传或即拍开启但未连接时发恢复提醒；重开应用时 `resumePending` 按持久偏移续跑。**手动“强行停止”后 Android 禁止自启，需手动重开一次，重开后会续传。**
- **大卡与空间**：流式写盘，内存与文件/总量无关；每块前检查剩余空间 ≥ 待传剩余 + 32 MB；索引与缩略图都是增量/按需，不会一次性拉取 128 GB 卡的原图。

### 三模式与视频

- **查看并传输**：浏览页筛选（全部照片 / JPG·HEIF / NEF / 视频）、大图预览（左右滑动切换）、单张或长按多选下载原图。
- **界面与主题**：默认白色主题（设置页和浏览页右上角切换白色/深色，持久化）；大图预览固定黑底便于看片。
- **传输锁定内容**：只认相机保护状态；「导入之前锁定的图片」关（默认）→ 首次扫描把现有锁定记为基线且本次不传，之后只传新锁定；开 → 传所有锁定且未导入项；有「扫描并传输」「重置基线」「锁定增量监听（0x4007）」和已锁定列表。
- **即拍即传（V3）**：开启时把现有照片记为基线不导入旧片；事件通道 + `0x90C7` 队列 + 2.2s 句柄差集三路兜底；仅自动传静态照片（按格式设置），视频跳过可手动下载；重连/服务恢复不重建基线，离线期间新拍照片补传。
- **视频（V2.5+）**：MOV/MP4 原文件不压缩不转码，初始 2 MiB 分块续传，保存到 `Movies/Z50II Connect`；无缩略图时占位不阻塞列表。

## 工程结构与构建

```
z50ii_connect/
├─ ptp-core/   # 自研 PTP/IP 客户端、Nikon 扩展、MediaKinds/校验/锁定规划/分块策略、模拟相机
├─ probe/      # CLI 协议探针（--demo 自检 / --host 真机探索）
├─ app/        # Android 应用（Compose UI、Room、连接/索引/缩略图/传输/即拍、前台服务、WorkManager）
├─ docs/       # baseline / versions / testing / usage-and-troubleshooting
└─ deliverables/apk/  # 四个 APK
```

- 工具链：JDK 17（`gradle.properties` 已指定 `org.gradle.java.home=C:/Users/Lenovo/.jdks/jbr-17.0.12`）、Android SDK（platform 35）、Gradle 8.9、AGP 8.7.3、Kotlin 2.0.21、Room 2.6.1、WorkManager 2.9.1、Coil 2.7.0。
- 构建某版：

```powershell
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :app:assembleDebug -Pstage=1  --console=plain   # V1
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :app:assembleDebug -Pstage=2  --console=plain   # V2
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :app:assembleDebug -Pstage=25 --console=plain   # V2.5
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :app:assembleDebug -Pstage=3  --console=plain   # V3
```

输出在 `app/build/outputs/apk/debug/app-debug.apk`，复制并按 `deliverables/apk/z50ii-connect-1.0.0-vX-debug.apk` 命名。

- 单元测试与模拟探针：

```powershell
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :ptp-core:test :probe:demoProbe --console=plain
```

## 验证状态（如实声明）

**已通过（本机自动化/模拟）：**

- `:ptp-core:test`：18 个 JVM 单元测试全部通过（握手/枚举/缩略图/GetObject、真机 6 字节裁剪响应包、ObjectInfo 位深与 6000 句柄不截断、智能设备配对 0x9439/0x952B/0x935A、分块下载、强制中途断线重连续传且 SHA‑256 一致、严格分块限制、拒绝 GUID、初始化失败重试、DeviceBusy、事件通道与 0x90C7 队列、事件 socket 断开；锁定规划 6 种语义、指纹/分块/重试策略）。
- `:probe:demoProbe`：内置模拟相机自检通过（120 对象/7 个锁定、150123 字节处断线后按偏移续传字节完全一致、ObjectAdded + 0x90C7 队列）。
- 四个 stage 的 `:app:assembleDebug` 全部 `BUILD SUCCESSFUL`；`aapt2` 确认包名/版本名/启动 Activity；`apksigner verify` 确认 V3 APK v2 签名有效。

**未执行（待你真机验证）：**

- 没有在真实手机/模拟器上启动过 UI；没有连接真实 Z50II 或 128 GB 卡；没有做 NikonLink 同机同卡对照。
- 真实固件下 GUID 接受度、`0x90C4`/`0x90C7`/保护位字段、两种 Wi‑Fi 拓扑、滑动帧率、锁屏 30 分钟/断网/相机休眠续传、系统回收/强行停止恢复、视频播放与大文件续传、即拍连拍补传，全部待测（清单见 `docs/testing.md` 第 3 节）。
- 已知实现偏差与限制（未做 Paging 3/相邻预取、视频速度与时长、暂停队列、热点加入失败自动跳系统 Wi‑Fi 接力、WorkManager 只提醒不直接拉前台服务等）见 `docs/baseline.md` 第 6 节与 `docs/versions.md` 末节。

**下一步**：请安装 `v3`，先按 `docs/usage-and-troubleshooting.md` 走连接；任何一步不顺或真机行为与预期不符，直接发「复制诊断摘要」+ 现象描述，下一版按真机数据调连接文案、分块参数与缩略图策略。