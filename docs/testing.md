# 测试记录

> 记录时间：2026-12-22 首轮；2026-12-23 根据真机 V3 连接反馈修复并重编，同日继续按真机反馈加入智能设备配对，随后按第三轮需求加入筛选修复、预览滑动、锁定预览、各页“传完删除相机原片”与默认白色主题并重编
> 结论先行：**JVM 单元测试（19 个，含受保护对象清保护后删除测试）、模拟相机探针自检、四版 APK 构建与打包签名校验已通过。** V3 修复版已在用户真机上**连接成功并能读取照片/视频**；上一轮已加入 Nikon 配对，本轮已编入筛选/滑动/预览/传完删除/主题改动。**真机上的配对稳定性、下载/续传、左右滑动手势、PTP 删除（含 JPEG/NEF/MOV 与受保护对象）和浅色主题视觉均尚未实测**。本环境无手机、adb 设备与 Z50II 相机，下文严格区分「已执行」与「待真机执行」。

## 1. 已执行且通过的自动化项

### 1.1 PTP 核心单元测试

命令：

```powershell
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :ptp-core:test --console=plain
```

最后一次结果（来自 `ptp-core/build/test-results/test/*.xml`）：

| 测试类 | 用例数 | 失败 | 错误 | 跳过 | 结果 |
| --- | --- | --- | --- | --- | --- |
| `com.z50iiconnect.ptp.PtpIpClientTest` | 10 | 0 | 0 | 0 | 通过 |
| `com.z50iiconnect.ptp.PtpProtocolTest` | 3 | 0 | 0 | 0 | 通过 |
| `com.z50iiconnect.ptp.logic.TransferLogicTest` | 6 | 0 | 0 | 0 | 通过 |
| 合计 | 19 | 0 | 0 | 0 | 通过 |

覆盖的行为（均针对内置模拟相机 / 纯逻辑，不是真机）：

- 握手（Init_Command_Request/Ack、Init_Event）、设备信息、存储 ID、对象列表、缩略图、`GetObject`。
- 真机固件风格裁剪响应包（`u16 响应码 + u32 事务号`，零参数时仅 6 字节）下 `OpenSession` 等命令不再越界读取。
- `ObjectInfo` 在 `ImagePixHeight` 与 `ParentObject` 之间含 `ImageBitDepth` 时文件名/Parent/序号不再错位。
- `GetObjectHandles` 返回 6000 个句柄时不被截断（原实现上限 4096，会在 128 GB 卡上丢图）。
- `DeleteObject`：普通对象删除；受保护 NEF 返回 `ObjectWriteProtected` 时先 `SetObjectProtection(handle,0)` 再删除；删除后对象从列表移除并产生事件。
- 智能设备配对序列 0x9439(9) → 0x952B 读配对码 → 0x935A(0x2001) 接受 → 0x9439(13) 退出，以及配对码数字解析。
- `GetPartialObject` 正常分块下载；强制在 150123/210000 字节处断开后重连并按偏移续传，最终文件 SHA-256 与源一致。
- 严格分块上限下的分块行为（模拟相机限制单次长度）。
- 相机拒绝 GUID（InitFail）的错误路径。
- 初始化失败自动重试。
- 命令返回 `DeviceBusy` 后的可恢复重试。
- 事件通道收到新拍 `ObjectAdded`（模拟 `0x4002`）以及 `0x90C7` 厂商事件队列读取。
- 事件 socket 断开能被检测并通知。
- `LockedPlanner` 锁定语义：开关关且未建基线时记录当前锁定为基线且不传；之后只传基线外新增锁定；开关开时传所有锁定且未导入项；已导入/已入队/格式不符跳过（含 `includeVideos` 的 V2.5/V3 行为）。
- 内容指纹 `SHA-256(文件名|大小)` 前 32 位稳定；`ChunkPolicy` 连续成功 3 次倍增、失败减半且下限 64 KiB 上限 4 MiB；`RetryPolicy` 5 次、退避 1/2/4/8 秒。

> 复用缓存时 `:ptp-core:test` 显示 `UP-TO-DATE`；上面的 XML 统计是最近一次实际执行的结果。若需强制重跑：追加 `--rerun-tasks`。

### 1.2 模拟相机协议探针

命令：

```powershell
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :probe:demoProbe --console=plain
```

结果（2026-12-22 实际运行输出摘要）：

- `握手成功：相机="NIKON Z 50II" 连接号=1 耗时=18ms`
- `设备：NIKON CORPORATION NIKON Z 50II 固件=C 1.11 序列号=DEMO00000001`
- `能力：GetPartialObject=true 0x90C4大缩略图=true 0x90C7事件队列=true 操作数=14`
- `存储卡：id=0x10001 … 总容量=128.0GiB 剩余=48.0GiB`；SDRAM `0xffffffff` 被跳过。
- `句柄枚举：卡 0x10001 共 120 个对象，耗时=0ms`
- 模拟相机共 120 个对象，锁定（保护位=1）7 个。
- 故障注入：`handle=51 DSC_0051.JPG 210000 字节`，首包 150123 字节后断开 → `从已有分段继续：offset=150123/210000` → `模拟断线续传文件比对：PASS（字节完全一致）`。
- 事件通道：模拟新拍 `handle=121`，收到 `ObjectAdded params=[121]`，`0x90C7 队列=1 条`。
- 结束行：`== 协议探针模拟自检全部通过 ==`，`BUILD SUCCESSFUL`。

### 1.3 Android 四版构建与 APK 打包校验

命令（四个 stage 各执行一次）：

```powershell
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :app:assembleDebug -Pstage=1  --console=plain
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :app:assembleDebug -Pstage=2  --console=plain
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :app:assembleDebug -Pstage=25 --console=plain
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :app:assembleDebug -Pstage=3  --console=plain
```

| 版本 | 构建结果 | APK 文件（`deliverables/apk/`） | `aapt2 dump badging` 实测 | 大小 |
| --- | --- | --- | --- | --- |
| V1 | `BUILD SUCCESSFUL` | `z50ii-connect-1.0.0-v1-debug.apk` | `package name=com.z50iiconnect.app versionCode=1 versionName=1.0.0-v1`；`application-label:'Z50II Connect'`；`launchable-activity: com.z50iiconnect.app.ui.MainActivity` | 约 57.7 MB |
| V2 | `BUILD SUCCESSFUL` | `z50ii-connect-1.0.0-v2-debug.apk` | `versionCode=2 versionName=1.0.0-v2` | 约 57.7 MB |
| V2.5 | `BUILD SUCCESSFUL` | `z50ii-connect-1.0.0-v2.5-debug.apk` | `versionCode=3 versionName=1.0.0-v2.5` | 约 57.7 MB |
| V3 | `BUILD SUCCESSFUL` | `z50ii-connect-1.0.0-v3-debug.apk` | `versionCode=4 versionName=1.0.0-v3` | 约 57.7 MB |

- 四版均 `compileSdk=35`、`targetSdk=35`、`minSdk=29`。
- `apksigner verify --verbose`（对最终 V3 APK）：`Verifies`，`Verified using v2 scheme (APK Signature Scheme v2): true`（debug 签名；未配置 release 签名）。
- Kotlin 编译：` :app:compileDebugKotlin` 与 KSP（Room 代码生成）均成功；仅有未使用 import 等非阻断警告。
- 测试 APK 为 **debug 签名**，仅用于自用安装/迭代，不适合直接上架应用商店。

### 1.4 真机反馈后的连接协议修复（2026-12-23）

**真机现象**：用户在 Android 手机热点模式（`ap0=192.168.234.66`，相机 `192.168.234.153:15740`）安装旧 V3，扫描与 TCP 探测通过，但连接报 `EOFException: Dataset truncated: need 4 at 6 of 6`，相机端显示“无法连接”；诊断摘要“日志尾部”为空。

**根因与修复**（已写入代码并重编四版）：

1. **命令响应包布局（直接根因）**：Z50II C 1.11 的响应 payload 是 `u16 响应码 + u32 事务号 + 可选 u32 参数`，无 4 字节 DataPhase / 2 字节 opcode。旧代码按 `u32 dataPhase + u16 respOpcode + u32 respTx` 读取，零参数响应仅 6 字节，读第 7–10 字节直接抛截断异常并关掉 socket。已改为真机布局；短包（<6 字节）给出可读错误与 hex；数据包按事务号过滤，避免旧分片串入。模拟相机 `sendResponse` 同步改为真实布局。
2. **ObjectInfo 漏读 `ImageBitDepth`**：`PtpDatasets.parseObjectInfo` 与模拟相机 `objectInfoBytes` 同步补上 `u32 bitDepth`，避免 Parent/Association/Sequence/文件名整体错位。
3. **句柄枚举 4096 截断**：`u32Array/u16Array` 不再静默截断到 4096，改为按剩余字节校验长度，支持 128 GB 卡上超过 4096 张的句柄列表。
4. **握手/通道兼容**：TCP connect 后等待 350 ms 再发 Init；Init_Command 尾部补 `u32 0x00010000`；默认 GUID 改为 Nikon 自家 App 宣告的 `00112233-4455-6677-8899-AABBCCDDEEFF`（测试仍可传自定义 GUID）；事件通道改为 best-effort（握手 8 秒超时，失败仅标记 `eventsAvailable=false`，不阻断命令通道/下载）；事件读线程回应 `PACKET_PROBE_REQUEST(13)`→`PROBE_RESPONSE(14)`；握手后命令读超时放宽到 45 秒。
5. **格式码**：NEF 使用真机值 `0xB101`、MOV 使用 `0x300D`，同时保留旧别名 `0x3811 / 0x300B` 兼容。
6. **诊断摘要空日志**：`doctorSummary()` 原先是异步刷新后立即读旧缓存（显示“暂无诊断日志”）。改为同步 `readTail(220)` 读最新日志；`ConnectionManager` 增加握手开始/成功、事件通道可用性、OpenSession、DeviceInfo、存储信息等步骤日志。

**验证（已执行）**：`:ptp-core:test` 16/16 通过；`:probe:demoProbe` 自检通过（含断线续传字节一致）；四版 APK 重新构建成功并覆盖 `deliverables/apk/` 同名文件（2026-12-23 00:49），V3 仍为 `versionCode=4 versionName=1.0.0-v3`。

**未执行**：修复后的 APK 尚未在用户真机复测；相机是否会接受完整握手载荷、事件通道在 Z50II 上是否可用、后续 `GetDeviceInfo/GetStorageInfo` 等实机字段仍需下一份诊断摘要确认。

### 1.5 真机第二轮反馈：连接成功，但相机停在“连接向导”且退出即断（2026-12-23）

**真机现象**：安装修复版 V3 后连接成功，App 已能读取照片与视频索引；但相机屏幕停在「连接向导｜正在将智能设备与照相机配对。请启动智能设备上的 SnapBridge 或尼康影速传并选择照相机。照相机 Z50_2_8088648」，按下返回/MENU 退出该界面就断开；尚未测试下载。

**原因**：相机处于 Nikon 智能设备配对向导。PTP/IP 数据通道虽然可用，但 App 没有像 SnapBridge 那样完成配对注册，所以相机一直等待官方 App 配对、不保存网络配置，离开向导即停止 Wi-Fi 服务。

**修复**（参考 NikonLink 已实机验证的 Z50II 厂商指令，均按 `ptp-core` 自有实现写入）：

1. 新增 PTP 厂商指令：`0x9439`（进入/退出配对模式，参数 9/13）、`0x952B`（读取一次性配对码，16 字节头 + u32 位数 + 单字节数字）、`0x935A`（完成配对，参数 `0x2001` 接受）。
2. `PtpIpClient.pairAsSmartDevice()` 串起完整配对序列，`finally` 退出配对模式；模拟相机实现这三条指令并返回配对码 `1472`，新增单测验证。
3. 连接成功并进入主界面后自动尝试一次配对（每台相机每进程只自动试一次，已成功配对过的相机键写入设置后续跳过）；主界面顶部显示进度条提示「若相机屏幕弹出确认，请在相机上按 OK / J」；成功/失败都有中文横幅，失败可点「重试」。
4. 设置页新增「相机配对」卡片：显示配对状态与说明，提供手动「配对相机 / 重新配对」按钮和「连接后自动完成配对」开关；「忘记上次连接」同时清除配对记录。
5. 配对若因 socket 超时等链路异常失败，会主动关闭旧会话并交给现有自动重连逻辑，避免 PTP 流失步。

**验证（已执行）**：`:ptp-core:test` 18/18 通过；`:probe:demoProbe` 自检通过；四版 APK 重新构建成功并覆盖 `deliverables/apk/` 同名文件（2026-12-23）。

**待真机确认**：配对后相机是否自动显示“配对完成”并退出连接向导、退出向导后 PTP 连接是否保持（若相机重启 Wi-Fi 连接，App 应自动重连并跳过重复配对）；随后验证下载/断点续传。

### 1.6 第三轮功能增强：筛选修复、预览滑动、锁定预览、传完删除、默认白色主题（2026-12-23）

**用户要求与处理**：

1. **JPG/RAW 筛选为空**：根因是 `MediaKinds.extensionOf` 返回大写扩展名（`JPG`/`NEF`），旧筛选代码用小写 `it.ext == "jpg"` 比较；“全部照片”走 `kindEnum` 所以正常。已改为 `MediaKinds.isJpeg/isHeif/isRaw` 大小写无关判断，RAW 统计同步修复。
2. **预览左右滑动**：浏览页与锁定页的大图预览重写为 `PhotoPreviewOverlay`（`HorizontalPager`），只在当前筛选/锁定结果内滑动；顶部显示 `n/N · 左右滑动切换`，底部状态与下载按钮跟随当前页；固定深色黑底。
3. **锁定页预览**：锁定列表条目可点击打开同一个预览层。
4. **各页“传完删除相机原片”**：设置持久化四个独立开关（`deleteAfterBrowse/Video/Locked/Live`，默认全关）；浏览页筛选下方、锁定页传输卡、视频页筛选下方、即拍页状态卡各有一个 `DeleteAfterTransferChip`，**点击开启时弹窗“是否开启‘传完删除相机原片’？”并说明不可恢复/失败不删/只影响新任务**；已开启时点击关闭不再弹窗。任务入队时记录开关状态；仅当传输完成、大小/文件头/SHA-256 校验、MediaStore 发布、Room 台账事务全部成功后才执行 PTP `0x100B DeleteObject`；受保护对象先 `0x1012(handle,0)` 清保护再删；失败或未传完不删。断线/进程重启后由 `drainPendingCameraDeletes()` 补删；补删前按文件名+大小核对/重定位句柄（避免重连后句柄变化误删或误判已删）。
5. **默认白色主题**：`Z50Theme` 默认 `darkTheme=false`，新增 `LightPalette`（白底/白卡/深色文字/深琥珀强调色）与 `DarkPalette`；设置页和浏览页右上角可切换并持久化；看大图保持黑底。
6. **数据库与模拟相机**：Room v1→v2，新增 `deleteAfterTransfer/deleteDone/deleteError` 三列（保留旧数据）；Demo 模拟相机支持删除与受保护对象清保护删除。

**验证（已执行）**：

- `:ptp-core:test`：19/19 通过（`PtpIpClientTest` 10、`PtpProtocolTest` 3、`TransferLogicTest` 6）。
- `:probe:demoProbe`：`BUILD SUCCESSFUL`（模拟自检通过）。
- `:app:compileDebugKotlin` 与四版 `:app:assembleDebug -Pstage=1|2|25|3`：均 `BUILD SUCCESSFUL`；四版 `aapt2` 版本码依次 1/2/3/4，`apksigner verify`：`Verifies`（v2 scheme true）。
- 本轮 APK（2026-12-23 编译，替换旧文件）：
  - v1：`60653113` bytes，SHA-256 前 12 位 `F2E5402D5B26`
  - v2：`60653117` bytes，SHA-256 前 12 位 `8617FD4996A0`
  - v2.5：`60653117` bytes，SHA-256 前 12 位 `A424897B6B66`
  - v3：`60653113` bytes，SHA-256 前 12 位 `2BA69C909B08`

**后续修复（2026-12-23）**：预览底部“下载原图”按钮被长状态文字挤压只显示一半——改为状态信息在上、全宽 48dp 按钮在下，Dialog 关闭 decorFitsSystemWindows 并保留系统栏 padding；仅重编 V3 APK。工程初始化 Git 并提交为可回退基线（APK 不入库）。真机确认按钮完整显示与点击范围。

**后续修复（2026-12-23）**：UI 第一阶段精简已落地——统一标题/卡片/间距；浏览页统计收敛为一行、RAW/视频角标、多选操作吸底并支持全选当前筛选；视频页紧凑列表与吸底批量操作；设置页分组（外观/传输/连接/诊断/关于）与日志折叠；锁定页“重置基线”加确认弹窗并明确语义。四版 APK 已重编；真机观感待复测。

**后续修复（2026-12-23）**：设置页传输队列预览改为默认 2 条并保留“显示全部/收起”；即拍页即拍记录默认 2 条并加“显示全部/收起”；删除即拍页“它是怎么做到不漏、不断的”技术说明卡及冗长副文案，设置页“关于”改为一句话。四版 APK 已重编；真机界面观感待复测。

**后续修复（2026-12-23）**：真机反馈连接页整体为黑色、选中“相机连我的手机热点”卡片变黑且黑字看不清。已确认连接页在 `Scaffold` 外无背景，透出深色 `window_bg`；已为连接页补主题背景/内容色，选中卡片改不透明高亮并固定字色，`window_bg` 改白、状态/导航栏浅色图标模式，浅色强调色加深为 `#9A5A00`；四版 APK 已重编。真机视觉待复测。

**未执行（待真机）**：浅色主题实际观感与状态栏/导航栏对比度；JPG/RAW 筛选在真机列表中的结果；连续左右滑动大图的内存/跟手性；锁定列表点开预览；PTP `DeleteObject` 在 Z50II 上删除 JPEG/NEF/MOV（尤其受保护文件先清保护再删）是否被固件接受；删除后缩略图网格/索引刷新、断线重连后的补删；开关弹窗交互；旧数据库覆盖升级是否平滑保留队列。

## 2. 未执行项（必须在真机上做，当前既未通过也未失败）

- [ ] 在真实 Android 手机上安装 APK 并冷启动，走完 Compose UI 全流程（本环境没有模拟器/真机执行过界面）。
- [ ] 与真实尼康 Z50II（任意固件，基线假定 C 1.11）建立 PTP/IP 连接。
- [ ] 两种 Wi-Fi 拓扑实测：相机连手机热点（STA）与手机连相机热点（AP）。
- [ ] 128 GB 卡（尤其 10,000+ 对象）的索引、滑动与内存实测。
- [ ] 锁屏/切后台 30 分钟、断网 3 次、相机自动休眠后的续传。
- [ ] 系统回收进程、厂商 ROM 杀后台、手动强行停止后的恢复差异。
- [ ] 视频原文件下载、系统播放器可播放性、数百 MB 以上大视频续传。
- [ ] 即拍即传连拍、写卡忙、短暂断线补传。
- [ ] 与 NikonLink 的同机同卡量化对照（未安装、未对比）。
- [ ] Android 15 目标下的 edge-to-edge 视觉检查、各厂商权限弹窗/热点设置入口兼容性。
- [ ] 白色/深色主题切换后各页面（连接、浏览、锁定、即拍、视频、设置、底部弹层、对话框）文字/图标对比度与状态栏图标。
- [ ] 浏览页 JPG/RAW/视频筛选结果、预览左右滑动边界（第 1 张/最后 1 张）、滑动时大图加载与内存。
- [ ] 锁定页点击条目预览、锁定页预览内下载与删除开关叠加。
- [ ] 各页开启“传完删除相机原片”弹窗确认、取消不生效；删除 JPEG/NEF/MOV 成功与失败反馈；受保护 NEF 删除；传输失败/断网/杀进程后不误删与重连补删。

## 3. 真机验收清单（拿到手机和相机后按序执行）

### A. 连接易用性

1. 安装 `v3`（或任意版本），首次启动按系统提示允许通知；若 Android 12 及以下扫描 Wi-Fi 时请求位置权限，允许或改用手动输入 SSID。
2. **手机热点模式**：按 App「打开热点设置」开启手机热点（建议 5GHz，密码 ≥8 位）；相机进入网络菜单 → 连接到智能设备 → Wi‑Fi 连接，若支持选择连接方式则连手机热点；回到 App 点「扫描并查找相机」→ 点发现到的 IP「连接」。期望：六步卡片按 网络就绪 → 发现地址 → 15740 可达 → PTP/IP 握手 → 打开会话 → 读取相机与存储卡 依次点亮；失败时停在具体步骤并显示原因/下一步。
3. **相机热点模式**：相机开启自身 Wi‑Fi；App 选「手机连相机 Wi-Fi」→「扫描相机 Wi-Fi」→ 点选相机 SSID → 输入相机屏幕 8 位密码 →「加入并连接」→ 系统提示无互联网时保持连接。期望：连接成功并出现「浏览」页；若手机会自动切回可上网的 Wi‑Fi，记录现象并用「连接医生」复制诊断摘要。
4. 故意制造异常：后台保留 SnapBridge、开启 VPN、关闭相机 Wi‑Fi 或停留在相机其他菜单，检查 App 与连接医生是否给出可执行的下一步；记录哪条提示不准确，用于改下一版文案。
5. 断线自动重试：连接成功后在传输时关闭再打开相机 Wi‑Fi，期望顶部出现「连接中断 · 正在自动重连（第 n 次）」，不要求重选照片，恢复后进度不归零；再次冷启动 App（热点模式、上次成功 IP 仍在）应自动尝试连接。

### B. 浏览流畅度

1. 首次连接 128 GB 卡：期望先出现网格与同步进度条（不整屏白屏等待）；同步期间可滑动/点击已加载项。
2. 快速连续滑动并反复打开/关闭大图预览 2 分钟：主观是否跟手、是否出现转圈卡死；记录对象总数、首屏出现时间、缩略图缓存大小（设置页可见）。
3. 断网后重进「浏览」：期望已缓存的索引和缩略图立即显示；未缓存的大图给出「当前未连接相机」提示。
4. 筛选「全部照片 / JPG·HEIF / NEF 原片 / 视频（V2.5+）」切换是否即时。

### C. 稳定传输与断点续传（核心）

1. 浏览页长按进入多选，选约 100 张混合 JPEG/NEF →「下载」。期望队列持久化、显示当前文件、百分比与字节进度；通知栏显示进度（未允许通知则不显示，但传输继续）。
2. 传输中息屏/切到其他应用 30 分钟；期间人为断 Wi‑Fi 3 次，其中一次等相机休眠后再恢复。期望：自动重连并按 `committedOffset` 续传；最终成功数 = 应传数，文件大小与相机信息一致，无重复保存（检查相册与 `Download/Z50II Connect/RAW`），无半截可见文件。
3. 传输中切换到「浏览」并快速滑动：期望缩略图最多等待一个传输块（约 1–4 MiB），不会等整张 RAW 传完才出图。
4. 人为让某个文件持续失败（如传输中格式化/删掉相机对象）：期望该文件最多重试 5 次后标 `FAILED`，其余文件继续；在队列点「重试」或失败单项重试可重新入队。
5. 设置页「取消全部待传」/单任务「取消此任务」后重新下载；以及杀进程/系统回收后重开 App：期望任务回到队列并按已保存偏移续传；手动「强行停止」后不能自启属系统限制，重开后仍应续传。
6. 传输中触发相机录像/拍照使相机忙：期望命令忙时退避，不误判永久失败。

### D. 锁定模式语义

1. 保持开关「导入之前锁定的图片」**关闭**（默认），且从未扫描过：进入「锁定」页点「扫描并传输锁定照片」。期望：当前卡上所有锁定照片被记为基线（界面显示基线数量），**本次不传输旧锁定照片**。
2. 在相机上解除一张照片锁定，再把另一张原本未锁定的照片设为锁定 → 再扫描或等待增量监听（需开启「锁定增量监听」）。期望：只传新变为锁定且未导入的那张。
3. 打开「导入之前锁定的图片」→ 扫描。期望：所有仍处于锁定且未导入台账的照片全部入队；已导入过的不再重复。
4. 关闭开关并「重置基线」→ 再扫描：期望按当前锁定集合重新建基线且不传（已导入记录保留）；重新打开开关再扫描：应补齐所有未导入锁定照片。
5. 把相机卡格式化或重插后重扫：通过内容指纹去重，不应重复保存同名同大小文件。

### E. 视频（V2.5 / V3）

1. 进入「视频」页：期望列出 MOV/MP4（若有）；无缩略图时显示占位，不阻塞列表。
2. 选 1 段短视频 + 1 段数百 MB 长视频下载：期望原文件保存到 `Movies/Z50II Connect`，进度显示字节/百分比/分块大小；完成后在系统文件管理器或相册里可正常播放。
3. 长视频传输中息屏、断网：重连后从偏移续传（`.part` 在应用专属目录），最终大小正确；取消后断点数据保留（任务取消不代表删除分片，重新下载会从零或按剩余空间策略重来，记录实际行为）。
4. 下载大视频时浏览照片/即拍即传：期望不发生相互删除或台账污染，即拍即传照片优先入队（优先级 100 > 浏览 20）。

### F. 即拍即传（V3）

1. 「即拍」页开启：期望建立基线（提示基线旧照片数量，不导入旧片），状态为「正在监听」。
2. 相机拍一张 JPEG：期望在数秒内出现在「即拍记录」并自动完成导入。
3. 连续拍 3–5 张 / 连拍：期望按顺序串行入队，不重复；确认无漏。
4. 关闭相机 Wi‑Fi 一段时间，拍几张后恢复：重连后（不重建基线）补传离线期间新拍照片。
5. 切后台/息屏一段时间再回来：期望前台服务与监听继续；若系统回收进程，重开后按持久偏移续传并保留基线。
6. 切换设置中格式为「仅 JPEG」或「仅 RAW」后再拍：只自动传符合格式的照片；视频不自动传（可在视频页手动下载）。

### G. 诊断与反馈

- 设置页「打开连接医生」查看：VPN、Wi‑Fi 开关、本机私有 IPv4 与网段、当前 SSID、SnapBridge 安装/占用提示、通知权限、电池优化；有动作的项可直接点按跳系统设置。
- 设置页「复制诊断摘要」粘贴给我：包含检查项、连接状态/当前步骤、索引与队列状态及脱敏日志尾部（不包含 Wi-Fi 密码）。
- 真机可用 `:probe` 直接验证协议（需在能访问相机的网络环境，例如电脑/手机热点同网段）：

```powershell
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :probe:run --args="--host <相机IP> --list --limit 20 --large-thumb --thumb 51 --download 51 --out D:\Android\dl\probe"
```

（`probe` 支持 `--demo`、`--host`、`--port`、`--guid`、`--name`、`--list`、`--limit`、`--all`、`--download`、`--out`、`--thumb`、`--large-thumb`、`--watch`、`--chunk`、`--timeout`；真机参数与行为未验证。）
## 2026-12-23 优化第二轮记录

- 单元测试新增 `NefEmbeddedJpegTest`（3 个用例：IFD 链取最大内嵌 JPEG、无 JPEG 返回 null、SubIFD 提取），合计 22/22 通过（PtpIpClientTest 10、PtpProtocolTest 3、TransferLogicTest 6、NefEmbeddedJpegTest 3）。
- `:app:compileDebugKotlin -Pstage=3` 与 `:app:assembleDebug -Pstage=3` 通过；APK 61,602,627 bytes，SHA-256 前 12 位 `D15937F29B22`，debug 签名校验通过，versionCode 4 / 1.0.0-v3。
- 待真机验证：预览底部按钮/文字是否完整可见、多选预览勾选、暂停/继续断点续传、速度/ETA 显示、日期分组与新筛选、RAW 离线预览、视频时长/系统播放、锁定页折叠与重连补扫。
## 2026-12-23 照片与视频合并记录

- 单元测试：`gradle :ptp-core:test --rerun-tasks` 通过，22/22（更新 `TransferLogicTest` 锁定视频与格式过滤用例：`includeVideos=true` 时 `TransferFormat.JPEG` 仍纳入 MOV、仅跳过 NEF）。
- 构建：`:app:assembleDebug -Pstage=3` 与 `:app:assembleRelease -Pstage=3` 均 `BUILD SUCCESSFUL`；release 产物 3,365,235 bytes，SHA-256 前 12 位 `202201895553`，versionCode 4 / 1.0.0-v3，已覆盖复制到 `deliverables/apk/z50ii-connect-1.0.0-v3-release.apk`。
- 已编译验证：双维度筛选（类型 × 状态）、预览视频下载/播放分支、锁定页视频角标/播放、删除旧 VideoScreen 后无残留引用。
- 待真机验证：浏览页照片+视频混排与组合筛选、多选混选下载、视频封面/时长/系统播放、锁定页扫描锁定视频并下载/删除/播放、旧队列 `MODE_VIDEO` 任务兼容。

## 2026-12-23 锁定内容下载免全盘扫描记录

- `startLockedScan(forceFullScan=false)` 在基线已建立且本地索引已加载时走缓存快速入队；仅首次/重新核对/重连补扫走完整核对。
- 锁定页新增“重新核对相机”；主按钮文案改为“下载锁定内容”。
- `:ptp-core:test` 通过，`:app:assembleRelease -Pstage=3` 通过；APK 大小与 SHA 见交付记录。
- 待真机验证：首次扫描后再次点“下载锁定内容”应秒入队且无“正在核对锁定状态 n/N”；锁定新内容由监听自动入队；“重新核对相机”能发现离线期间新锁定的内容。

## 2026-12-23 锁定页实时刷新记录

- `TransferManager` 新增锁定页增量轮询：新句柄入库、可见时轮转复核已有对象、新锁定自动按基线规则入队；`LockedScreen` 在页面可见/前台时开启，离开或切后台关闭。
- 单元测试与 `:app:assembleRelease -Pstage=3` 通过。
- 待真机验证：保持连接后在相机上新拍并锁定，锁定页 1–3 秒内出现；在相机上锁定/解锁一张旧照片，锁定页随之出现/消失；点“下载锁定内容”不会触发全盘扫描。

## 2026-12-23 即拍即传视频 / 单排多选筛选 / 按钮精简记录

- 单元测试与 `:app:assembleRelease -Pstage=3` 通过；release 3,365,235 bytes，SHA-256 前 12 位 `2283A16FD631`，已覆盖 `deliverables/apk/z50ii-connect-1.0.0-v3-release.apk`。
- 已编译验证：`LiveCaptureEngine` 视频入队与删除开关沿用 `MODE_LIVE`；浏览页单排筛选与默认选择圈；`InfoButton` 与各页精简文案。
- 待真机验证：即拍即传拍视频自动传并删原片；浏览页缩略图始终显示选择圈、预览内勾选、多选混选下载；单排筛选横向滑动与多选组合（如 视频+已锁定、RAW+视频+未锁定）；各页 `i` 说明弹窗与按钮文案。

## 2026-12-23 锁定内容缓存陈旧修复记录

- 场景：浏览页已看到新拍照片（缓存为未锁定），在相机上锁定后进入锁定页，点“下载”应能立即识别并入队。
- 打开锁定页即触发一次增量刷新；点“下载”快速入队前刷新最新 32 条未锁定缓存项的保护位。
- 单元测试与 `:app:assembleRelease -Pstage=3` 通过；release 3,381,619 bytes，SHA-256 前 12 位 `1F774E10D12A`。
- 待真机验证：新拍两张→浏览页出现→相机上锁定→锁定页出现并点“下载”可入队；导入旧锁定关闭/开启两种基线模式下均生效。

## 2026-12-23 锁定状态自动同步 + 手动刷新记录

- 自动同步：新拍/增量新增对象进入观察名单，连接期间定期刷新保护位；事件监听不再依赖“增量监听”开关；浏览页与锁定页共享 Room 缓存状态。
- 手动刷新：锁定页“刷新锁定”全量读取保护位并显示进度，只更新状态不自动入队；`i` 说明解释离线期间补锁场景。
- 单元测试与 `:app:assembleRelease -Pstage=3` 通过；release 3,381,619 bytes，SHA-256 前 12 位 `4C7A5A7845DE`。
- 待真机验证：拍两张并在相机锁定，不点刷新时浏览页锁标/已锁定筛选/锁定页自动更新；关闭增量监听时状态仍更新但不自动入队；软件重启后旧照片在相机补锁，点“刷新锁定”后出现并可下载；刷新期间进度与中断提示正常。

## 2026-12-23 即拍设为首页记录

- 底部导航顺序与默认页已改为 即拍 / 浏览 / 锁定 / 设置；浏览页未改动。
- 即拍页使用现有 ZCard、状态色、字体与主色按钮，移除独立说明卡；开启按钮全宽 56dp。
- 单元测试与 `:app:assembleRelease -Pstage=3` 通过；release 3,381,619 bytes，SHA-256 前 12 位 `6D659B464CCA`。
- 待真机验证：启动默认进入即拍、四 Tab 顺序、浅色/深色主题下按钮与状态卡显示、开启/关闭与传完删原片正常。

## 2026-12-23 白色主题科技感改版记录

- `:ptp-core:test :app:assembleRelease -Pstage=3` 通过；release 3,381,619 bytes（与上一版一致），SHA-256 前 12 位 `09334FA3E07B`，已覆盖 `deliverables/apk/z50ii-connect-1.0.0-v3-release.apk`。
- 已编译验证：主题配色、`PrimaryGradientButton`/`StatusDotLabel`/`ZCard` 新样式、即拍首页 hero 布局、锁定页主卡片、浏览页筛选与底部导航样式。
- 待真机验证：浅色/深色主题下即拍首页环形图标与渐变按钮显示、锁定页渐变按钮与刷新胶囊、浏览页筛选选中态、底部导航选中胶囊；以及开启/关闭即拍、锁定下载/刷新、多选筛选回归。

## 2026-12-23 白色主题亮琥珀修复 + 预览底部安全区记录

- `:ptp-core:test :app:assembleRelease -Pstage=3` 通过；release 3,381,747 bytes，SHA-256 前 12 位 `9367B6444B8E`，已覆盖 `deliverables/apk/z50ii-connect-1.0.0-v3-release.apk`。
- 已编译验证：浅色强调色与 onPrimary、设置页主题按钮文案、预览 Dialog 安全区与底部面板边距。
- 待真机验证：白色主题下各页主按钮/图标/筛选标签为亮琥珀色；设置页“白色/深色”按钮高度正常；浏览预览与锁定预览底部“尚未导入/已导入/下载/播放”面板完整显示且留有富余空间。

## 2026-12-23 连接页 STA 步骤文案记录

- 仅修改连接页操作步骤文案，补齐 Z50II 相机端 STA mode 创建配置文件的路径与配对向导停留提示；待真机按新步骤走一遍确认文案与相机屏幕一致。
