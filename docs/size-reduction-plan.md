# V3 APK 体积分析与缩减方案（2026-12-23）

## 1. 现状拆解（实测）

当前 V3 debug APK：**61,602,627 bytes ≈ 58.8 MiB**（约 61.6 MB）。

按 ZIP 内类别统计：

| 类别 | 压缩后大小 | 占比 | 说明 |
| --- | ---: | ---: | --- |
| `classes*.dex`（12 个） | 57.39 MB | 93.2% | 全部是代码与调试信息 |
| `resources.arsc` | 0.40 MB | 0.7% | 资源表 |
| `lib/*`（4 个 ABI） | 0.04 MB | 0.1% | 仅 `libandroidx.graphics.path.so`，可忽略 |
| 图片 / 资源 / META-INF 等 | < 0.1 MB | < 0.2% | 没有大图、没有 assets、没有下载的模型/组件 |

**结论：不是下载了组件或素材，也不是 native 库，而是 dex 代码包太大。**

`apkanalyzer dex packages` 的主要代码来源（debug 未压缩）：

| 包/依赖 | 方法数 | 代码大小 | 原因 |
| --- | ---: | ---: | --- |
| `androidx.compose.material.icons`（extended） | 约 13,000+ | 约 14 MB | `material-icons-extended` 把 4 套共 9,800+ 个图标全打进包，我们只用了约 40 个 |
| Compose UI / Foundation / Material3 / Runtime | 约 53,000 | 约 5.2 MB | Compose 框架本身 |
| 项目自身 `com.z50iiconnect` | 4,617 | 0.73 MB | 业务代码 |
| OkHttp / Coil / Okio | 约 6,300 | 约 0.67 MB | Coil 图片加载带了 OkHttp |
| Room / WorkManager / Lifecycle / Core | — | 约 1.2 MB | 数据库、周期恢复任务、生命周期 |

另外两个放大因素：

1. **当前交付的是 debug 包**：默认不开启 R8 混淆、不裁剪未用类/方法、不做资源压缩，还额外带 `debugImplementation("androidx.compose.ui:ui-tooling")` 调试工具；dex 被拆成 12 个且含完整调试信息。
2. **`material-icons-extended`** 是最大的单一依赖，仅图标就占了代码的近四分之一。

其他 2–3 MB 的同类 APP 通常同时满足：release + R8 裁剪、没有引入整套图标库、没有同时塞入 Compose + Room + WorkManager + Coil。

## 2. 缩减目标（分阶段）

| 阶段 | 动作 | 预计体积（release） | 风险 / 代价 |
| --- | --- | ---: | --- |
| 现状 | V3 debug，不裁剪 | 61.6 MB | — |
| 阶段 1（必做，收益最大） | 用 release 构建：`isMinifyEnabled=true`、`isShrinkResources=true`、配置 R8 keep 规则；release 使用 debug 签名或独立签名；不再交付未裁剪 debug 包 | **约 8–12 MB** | 需要 1 轮真机回归，确认 Room/Compose/Coil/WorkManager 未被误裁 |
| 阶段 2（去掉最大依赖） | 移除 `material-icons-extended`，只保留实际用到的约 40 个图标（本地 `ImageVector` 或 Material core 自带图标） | **再降到约 6–9 MB** | 纯 UI 替换，逐个图标视觉核对；不改功能 |
| 阶段 3（按需瘦身） | 去掉 Coil+OkHttp，改用 `BitmapFactory` + 内存/磁盘 LRU（我们已有 `ThumbCache`）；评估去掉 WorkManager（改用打开 App 时恢复队列）；`packaging` 排除多余 META-INF；按 ABI 拆分或只留 arm64-v8a | **约 4–7 MB** | 需要改缩略图加载/恢复逻辑，回归成本中等 |
| 阶段 4（极限 2–3 MB） | 移除 Compose/Room 等重框架，改原生 View + 手写 SQLite | 不建议 | 等于重写整个 UI 和数据层，功能与稳定性风险远大于收益 |

**建议落地顺序：阶段 1 → 真机回归 → 阶段 2。** 预计两阶段后安装包可稳定到 **6–9 MB**，功能与当前完全一致；如果继续做阶段 3，可到 **5 MB 左右**。2–3 MB 对「Compose + 数据库 + 后台队列」来说不现实，不建议为了数字牺牲稳定性。

## 3. 阶段 1 具体改动清单

1. `app/build.gradle.kts`：
   - release 增加 `signingConfig = signingConfigs.getByName("debug")`（或新建固定 release key，避免以后升级签名不一致）。
   - `release { isMinifyEnabled = true; isShrinkResources = true; proguardFiles(...) }`。
2. 新增 `app/proguard-rules.pro`：
   - Room：保留 `androidx.room.**`、生成的 `*_Impl`、实体类字段。
   - WorkManager：保留 `RecoveryWorker` 及其构造函数。
   - Coil / OkHttp：保留其反射用类（Coil 2.7 基本无需额外规则，先跑一遍确认）。
   - Compose：通常无需额外规则，保留默认即可。
3. 打包时排除 `META-INF/*.version`、`DebugProbesKt.bin` 等无用文件。
4. 验收：release APK 安装后验证连接、索引、缩略图、预览、下载/续传、暂停、删除、锁定、即拍、视频播放、设置主题。
5. 交付命名：`z50ii-connect-1.0.0-v3-release.apk`，保留 debug 包仅供本地调试。

## 4. 阶段 2 具体改动清单

1. 统计实际使用的图标：`AppRoot`、`Components`、`ConnectScreen`、`LibraryScreen`、`LiveScreen`、`LockedScreen`、`SettingsScreen`、`VideoScreen` 共约 40 个 `Icons.Rounded.*`。
2. 新建 `ui/AppIcons.kt`，用本地 `ImageVector` 定义这些图标（或改用 `material-icons-core` 自带的少量图标 + 自绘 SVG path）。
3. 删除 `implementation("androidx.compose.material:material-icons-extended")`。
4. 逐个页面核对图标显示，再构建 release。

## 5. 附：本轮顺带修复的问题

即拍即传报错 `已导入；删除相机原片失败: Ptp DeviceBusy`：

- 原因：相机刚拍完照片后仍在把文件写入存储卡，此时立刻执行 `DeleteObject`，相机返回 `DeviceBusy`。
- 修复：删除遇到 `DeviceBusy` 时先做 3 次短间隔重试（0.5s / 1s / 1.5s）；仍忙则保留“待删除”状态，在后台按 3s 递增间隔继续重试（最多 5 轮），不再立即显示失败；重试成功后界面自动变为“已导入并删除相机原片”。
- 只有连续 5 轮都忙才提示删除失败，避免偶发 Busy 打断即拍流程。