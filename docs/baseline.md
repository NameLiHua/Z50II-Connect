# 第 0 轮基线与参考记录

> 记录时间：2026-12-22（UTC+8）
> 状态说明：本文件如实区分「已完成」和「未执行」。当前开发环境没有连接手机（adb 设备列表为空）、没有 Z50II 相机，也没有 128 GB 存储卡，因此 **未执行真机探针、未执行同机同卡的开源 APK 对照**。本文件中的协议基线来自公开资料与项目内置的模拟相机自检；真机数据待你安装 APK 后用「连接医生 → 复制诊断摘要」和 `probe` 工具补齐。

## 1. 开发环境检查（已完成）

| 项目 | 实际值 |
| --- | --- |
| 工程目录 | `D:\CodeLife\Code\z50ii_connect` |
| JDK | `C:\Users\Lenovo\.jdks\jbr-17.0.12`（JDK 17；系统 PATH 上的 `java` 是 JDK 8，未使用） |
| Android SDK | `D:\Android\android-sdk`，platform `android-35`，build-tools `35.0.0`（AGP 8.7.3 首次构建时另装 `34.0.0`） |
| Gradle | `D:\Android\gradle\gradle-8.9\bin\gradle.bat` |
| 构建插件 | AGP 8.7.3、Kotlin 2.0.21、KSP 2.0.21-1.0.28、Compose BOM 2024.10.01、Room 2.6.1、WorkManager 2.9.1、Coil 2.7.0 |
| 应用标识 | `com.z50iiconnect.app`，minSdk 29（Android 10），compileSdk / targetSdk 35 |
| 手机 / adb 设备 | 无（未连接真机） |
| 尼康 Z50II 相机 / 128 GB 卡 | 无（未连接相机） |

## 2. 开源参考与取舍（仅查阅公开资料，未拉取或复制代码）

| 项目 | 公开资料中核实到的事实 / 用途 | 本项目如何取舍 |
| --- | --- | --- |
| NikonLink（Android / Kotlin / Compose） | 仓库：`https://github.com/AchooLuv/NikonLink`。其 `docs/PROTOCOL.md`、`docs/USAGE.md`、`app/src/main/java/com/achooluv/nikonlink/transfer/Downloader.kt` 记录了 Z50II（固件 C 1.11）的 PTP/IP 路径与厂商扩展：<br>• 双 TCP `15740` 命令/数据通道与事件通道；<br>• `GetDeviceInfo`、`GetStorageIDs`、`GetObjectHandles`、`GetObjectInfo`、`GetThumb`、`GetPartialObject`；<br>• Nikon 厂商操作：`0x90C4` 大缩略图（约 1600×1200）、`0x90C7` 事件队列、`0x9209` 厂商存储 ID、`0x9407/0x9408` 标记队列、`0x9439/0x952B/0x935A` 配对；<br>• `GetPartialObject` 支持 1/2/4/8 MiB 分块续传；<br>• 其实现使用前台服务、网络绑定与心跳。 | 该仓库 **未声明开源许可证**（查阅时状态），因此不复制任何代码、不引入其依赖、不照搬交互；只把上述内容当作“待复核的协议线索”，在 `ptp-core` 中独立实现（Kotlin 自研 PTP/IP 客户端）。 |
| AeroShutter（MIT） | 另一个 PTP/IP 连接与相机控制实现（MIT 许可，可用于交叉核对握手、会话、事件处理）。 | 仅作方法论交叉核对，未把代码带入工程。 |
| libgphoto2 / airnef / ptpip | 用于核对 ISO 15740 PTP/IP 报文、尼康厂商操作码、对象信息与事件流程。 | 只核对协议事实，不把桌面库塞进 APK。 |
| PixelBridge | iOS 端“本地 Wi-Fi 发现相机、浏览缩略图、保存原图”的交互参考。 | 仅交互思路参考。 |
| 尼康 Z50II 在线说明书 | 无线连接章节：`https://onlinemanual.nikonimglib.com/z50II/zh-cn/24-02.html`；规格：`https://onlinemanual.nikonimglib.com/z50II/zh-cn-prc/15-08.html`。 | 用于连接向导文字；相机菜单具体名称可能随固件/语言版本不同，向导里用“如果相机只显示自己的 Wi-Fi 名称，说明它只支持相机热点，请改用另一种方式”兜底，不假装确定。 |

### 对公开实现不足的补强点（设计取向）

| 常见做法（公开实现中观察到） | 本项目做法 |
| --- | --- |
| 照片列表与缩略图主要放内存、按页追加；网格每格请求大缩略图；所有缩略图共用一个串行锁 | Room 持久索引（重启/重连可立即先显示缓存）+ 磁盘两级缩略图缓存（`cacheDir/thumbs_v2`，约 450 MB LRU）+ 内存 Coil 缓存；同一对象 single-flight；连接内连续失败 2 次则该会话跳过，避免拖垮网格；缩略图与传输共用带优先级调度器，传输分块 1–4 MiB 自适应，块间让路给可见缩略图 |
| 保活、重连、当前下载任务混在一起 | 连接监督器与传输任务解耦：`ConnectionManager` 只管网络绑定/握手/无限退避重连；`TransferManager` 每块持久化已提交偏移与分块大小，断线/重启后按偏移续传，单文件 5 次失败后隔离，不阻塞队列 |
| 导入记录按“句柄 + 大小”；自动拉取以最大句柄为基线 | 导入台账用内容指纹 `SHA-256(文件名|大小)` 前 32 位十六进制 + 最终 SHA-256 记录；锁定基线用“保护集合指纹 + 卡状态”，而不是最大句柄，换卡/重建索引不误判 |

## 3. 模拟相机自检结果（已通过，非真机）

命令：

```powershell
D:\Android\gradle\gradle-8.9\bin\gradle.bat -p D:\CodeLife\Code\z50ii_connect :probe:demoProbe --console=plain
```

内置模拟相机（`ptp-core/src/main/kotlin/.../demo/DemoPtpServer.kt`）监听 `127.0.0.1` 随机端口，2026-12-22 最后一次运行摘要：

- 握手成功：相机 `NIKON Z 50II`，固件 `C 1.11`，序列号 `DEMO00000001`，连接号 1，耗时约 18 ms。
- 能力：`GetPartialObject=true`、`0x90C4 大缩略图=true`、`0x90C7 事件队列=true`。
- 存储：SD 卡 `0x00010001`，卷标 `Z50II-128G`，总容量 128.0 GiB、剩余 48.0 GiB；SDRAM `0xFFFFFFFF` 被过滤。
- 对象枚举：120 个对象（JPG / NEF / HEIF / MOV / MP4 混合），耗时 0 ms（本机回环，不代表真机）。
- 保护位：`protection=1` 的对象 7 个（模拟规则 `handle % 17 == 0`）。
- 故障注入下载：`handle=51`、`DSC_0051.JPG`、210000 字节；首包写到 150123 字节时强制断开（`EOFException: Socket closed by camera`）；按已有分段 `offset=150123` 重新连接继续，最终文件 SHA-256 `957d825b…` 与模拟源 **字节完全一致 PASS**，尝试次数 2。
- 事件通道：模拟新拍一张 `handle=121`，事件通道收到 `ObjectAdded params=[121]`，`0x90C7` 队列 1 条。
- 结论行：`协议探针模拟自检全部通过`。

单元测试结果见 `docs/testing.md`（`:ptp-core:test` 共 18 个，0 失败）。2026-12-23 根据真机反馈：第一轮修正命令响应布局（`u16 code + u32 tx + params`）、`ObjectInfo` 的 `ImageBitDepth`、句柄数组 4096 截断与握手兼容项（`docs/testing.md` 1.4）；第二轮确认真机连接成功并可读取媒体，补充 Nikon 智能设备配对 `0x9439/0x952B/0x935A` 解决相机停在连接向导、退出即断（1.5）。

## 4. 选定的缩略图策略（初始值，待真机调参）

| 用途 | 首选 | 回退 |
| --- | --- | --- |
| 网格小图（small） | 标准 `GetThumb` | Nikon `0x90C4` 大缩略图 |
| 预览大图（large） | Nikon `0x90C4` 约 1600×1200 JPEG | 标准 `GetThumb`；再退到已缓存小图 |

- 缓存键：`sha256("cameraKey|storageId|fingerprint")` 取 32 位十六进制，文件 `_s.jpg` / `_l.jpg`；不按句柄做键，换卡/句柄变化不会张冠李戴。
- 磁盘上限约 450 MB，超限裁剪最旧（更新访问时间做 LRU）到 80%；只缓存可重建缩略图，不影响已导入原图。
- 网格列宽 `GridCells.Adaptive(104.dp)`；仅可见格子发起加载；请求进 `PtpScheduler`，优先级：传输块 0（不可打断）→ 可见缩略图 1 → 预览 2 → 索引 3 → 保护位检查 4（数值越小越优先）。
- **以上是设计默认值，不是真机实测最优值。** 真机应记录 `GetThumb` 与 `0x90C4` 实际字节数与耗时后再调。

## 5. 真机待核实风险清单（未执行）

- [ ] 2026-12-23 更新：已把 `DEFAULT_GUID` 改为 Nikon 自家 App 的固定 GUID `00112233-4455-6677-8899-AABBCCDDEEFF`、Init 尾部补 `0x00010000`、connect 后等 350 ms、事件通道 best-effort；真机已能进入 PTP 阶段（旧版失败在命令响应解析），修复后能否完整握手仍待用户复测。
- [ ] `0x90C4` 返回图像的实际分辨率/字节数/耗时，是否所有对象都有；JPEG/HEIF/NEF 是否均可取。
- [ ] `GetObjectInfo` 的 `protection` 字段是否准确反映相机“锁定（保护）”；若某些固件不通过标准字段暴露保护状态，需改用厂商标记队列（`0x9407/0x9408` 等）并复核。
- [ ] `GetPartialObject` 单次最大可接受长度、严格分块限制、4/8 MiB 实测表现；当前自适应上限 4 MiB、初始 1 MiB（视频 2 MiB）。
- [ ] `0x90C7` 事件队列可用性、`0x4002` 拍照后事件时序（写卡期间是否会提前出现句柄）。
- [ ] 手机热点模式：Z50II 是否支持 STA（接入手机热点）菜单及其准确名称；热点网段下 `15740` 是否被客户端隔离阻断。
- [ ] 相机热点模式：`WifiNetworkSpecifier` 在目标手机品牌/系统上的弹窗与保持行为，相机网关/DNS 候选能否命中。
- [ ] SnapBridge 后台占用、VPN、系统自动切网（WLAN+/智能切换）对连接的影响与提示是否命中实际原因。
- [ ] 128 GB 卡 10,000+ 对象时句柄枚举、`GetObjectInfo` 补齐耗时、快速滑动帧率与内存稳定性。
- [ ] 锁屏/切后台 30 分钟、断网 3 次、相机自动休眠一次时 `TransferService` 保活与重连恢复表现。
- [ ] 进程被系统回收后的 `START_STICKY` 行为（各厂商 ROM 差异大）与重开应用续传。
- [ ] NikonLink 同机同卡对照基准（首屏耗时、缩略图加载、连续滑动卡顿、连续传 100 张断线次数与恢复、内存占用）：**未执行**（本环境无手机/相机/卡）。

## 6. 与已批准计划的偏差说明

- 计划中的 Paging 3 未引入，浏览列表使用 Room `Flow` + `LazyVerticalGrid` + 稳定 key，已具备持久化与增量刷新，但未实现分页/相邻大图预取与“滚动时主动取消已离屏缩略图请求”（当前为可见格子按需加载，离屏请求由连接/切换页面自然取消，未做显式取消）。
- 计划中的“扫描锁定前显示预计 X GB”未实现为预扫描对话框；当前点击扫描后显示进度并在结果中汇总，已锁定列表顶部显示数量与传输状态。
- `WorkManager` 看门狗当前只发恢复提醒通知，不尝试在后台直接启动前台服务（遵守 Android 12+ 后台启动 FGS 限制）；用户点击通知或重开应用后续传。
- 相机热点 `WifiNetworkSpecifier` 加入失败后给中文提示与下一步，未自动回退到系统 Wi-Fi 设置并接力握手（用户可在系统设置手动加入后重试）。
- 视频与即拍页未实现速度/剩余时间估算与时长展示；视频原文件与断点续传已实现。