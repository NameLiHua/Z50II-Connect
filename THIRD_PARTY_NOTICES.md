# 第三方组件与参考资料说明

Z50II Connect 的应用代码以 MIT License 开源（见 `LICENSE`）。本文件列出构建时使用的第三方开源库，以及开发过程中查阅过的公开资料。**本项目没有复制任何第三方项目的源码，也没有引入第三方 PTP 实现库。**

## 1. 运行时依赖（通过 Gradle / Maven 引入）

| 组件 | 用途 | 许可证（以各项目仓库为准） |
| --- | --- | --- |
| AndroidX Core KTX (`androidx.core:core-ktx`) | Android 基础扩展 | Apache License 2.0 |
| AndroidX Activity Compose (`androidx.activity:activity-compose`) | Compose Activity 集成 | Apache License 2.0 |
| AndroidX Lifecycle (`lifecycle-runtime-ktx`, `lifecycle-runtime-compose`, `lifecycle-viewmodel-compose`) | 生命周期与 ViewModel | Apache License 2.0 |
| Jetpack Compose（BOM `2024.10.01`，含 UI、Foundation、Material3、Material Icons Extended） | 声明式 UI | Apache License 2.0 |
| Room (`androidx.room:room-runtime`, `room-ktx`, `room-compiler`) | 本地数据库（索引、任务队列、台账、基线） | Apache License 2.0 |
| WorkManager (`androidx.work:work-runtime-ktx`) | 恢复提醒后台任务 | Apache License 2.0 |
| Kotlin Coroutines (`kotlinx-coroutines-android`) | 异步与并发 | Apache License 2.0 |
| Coil (`io.coil-kt:coil`, `coil-compose`) | 图片加载与内存位图缓存 | Apache License 2.0 |
| Kotlin Standard Library | 语言运行时 | Apache License 2.0 |

完整依赖版本见 `app/build.gradle.kts`、`ptp-core/build.gradle.kts`、`probe/build.gradle.kts`；实际许可证文本可在各依赖的 Maven / GitHub 仓库中获取。

## 2. 查阅过的公开资料（未复制代码）

| 来源 | 查阅内容 | 使用方式 |
| --- | --- | --- |
| [NikonLink](https://github.com/AchooLuv/NikonLink) | 公开文档与代码中记录的 Z50II PTP/IP 路径、Nikon 厂商操作码（`0x90C4`、`0x90C7`、`0x9209`、`0x9407/0x9408`、`0x9439/0x952B/0x935A`）、`GetPartialObject` 分块等协议线索 | 仅作为互操作性协议事实参考；未复制源文件、未引入依赖、未照搬交互。查阅时该仓库未声明开源许可证。 |
| AeroShutter（MIT） | PTP/IP 连接、会话与事件处理方法论 | 仅交叉核对，未带入代码。 |
| libgphoto2 / airnef / ptpip | ISO 15740 PTP/IP 报文格式、尼康厂商操作码、对象信息与事件流程 | 只核对协议事实，不将桌面库放入 APK。 |
| PixelBridge（iOS） | 本地 Wi‑Fi 发现相机、浏览缩略图、保存原图的交互参考 | 仅交互思路参考。 |
| 尼康 Z50II 在线说明书 | 无线连接章节与相机规格 | 用于连接向导文案与兜底提示。 |

## 3. 协议与商标声明

- PTP / PTP/IP 为 ISO 15740 定义的互操作性标准；本文提到的操作码、报文格式与相机行为属于协议事实。
- “Nikon”“Z50II”等名称与商标归尼康公司所有；本项目为非官方开源工具，与尼康公司无关联、未获其背书。
- Android、Jetpack、Kotlin 等名称与商标归各自权利人所有。