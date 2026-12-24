# iOS 版安装指南（未签名 IPA 怎么装到 iPhone）

> 适用产物：Release `ios-m7-final` 的 `Z50IIConnect-unsigned.ipa`（或 Actions artifact `Z50IIConnect-unsigned-ipa`）。
>
> **先说明：未签名 IPA 不能直接安装**。iOS 强制要求 App 带有效代码签名（且签名要绑定到具体设备），所以任何 IPA 都必须在安装前用 Apple ID 重新签名。这不是本项目的缺陷——用免费 Apple ID 即可完成，零成本，只是每 7 天要重签一次。项目没有（也不应该索要）任何人的 Apple ID，签名必须在**你自己的电脑 + 你的 Apple ID** 上完成。

## 方案 A：免费 Apple ID 自签（推荐，0 元）

限制（Apple 官方规则）：签名有效期 **7 天**；同一 Apple ID 最多同时签 **3 个**自签 App；不能使用需要付费账号的 Capability（本项目不需要——`NEHotspotConfiguration` 入网相机本来就没作为主打）。

### A1. Windows 电脑：Sideloadly（最简单，推荐）

1. 在 Windows 上安装 **iTunes**（Apple 官网版或 Microsoft Store 版）和 **iCloud**（Sideloadly 依赖它们和 Apple 服务通信）。
2. 下载并安装 [Sideloadly](https://sideloadly.io/)（免费）。
3. 用数据线把 iPhone 连到电脑，iPhone 上弹「要信任此电脑吗」→ 点**信任**并输入锁屏密码。
4. 打开 Sideloadly：
   - **IPA**：把 `Z50IIConnect-unsigned.ipa` 拖进去；
   - **Apple ID**：填你的 Apple ID（邮箱）；
   - **Password**：你的 Apple 密码（只在本机用于向 Apple 申请临时签名证书，不会上传到本项目）；
   - 可选改 **Bundle ID**：如果提示 `com.z50iiconnect.app` 已被占用，改成带自己后缀的（例如 `com.z50iiconnect.app.你的名字`），Sideloadly 会自动改；
   - 点 **Start**，Apple 可能要求输入双重认证验证码，按提示填写。
5. 装完后，在 iPhone 上：**设置 → 通用 → VPN 与设备管理 → 开发者 App → 信任「你的 Apple ID」**。
6. 打开 App，首次会弹「允许 Z50II Connect 查找并连接本地网络设备」→ 点**允许**（否则扫描不到手机热点里的相机，15740 端口）。

### A2. Mac 电脑：Xcode 直接运行（需要 Xcode + XcodeGen）

```bash
brew install xcodegen
cd ios/App
xcodegen generate
open Z50IIConnect.xcodeproj
```

1. 用数据线连 iPhone（信任此电脑），在 Xcode 菜单 **Window → Devices and Simulators** 确认设备出现。
2. 选中工程 target `Z50IIConnect` → **Signing & Capabilities** → 勾选 **Automatically manage signing** → **Team** 选你的个人 Team（Personal Team，免费 Apple ID 登录 Xcode 后出现）；如果提示 Bundle Identifier 冲突，改成唯一值（如 `com.z50iiconnect.app.你的名字`）。
3. 顶部运行目标选你的 iPhone → 点 **Run**（▶）。
4. 首次安装后同 A1 第 5、6 步：iPhone 上信任开发者、App 内允许本地网络。

### A3. 自动续签（怕忘 7 天过期再选）

- **AltStore Classic**：电脑装 AltServer（Windows 需 iTunes + iCloud），iPhone 装 AltStore；同一 Wi-Fi 下 AltServer 会定期自动刷新签名，手机需装 AltStore 并保持同一局域网。稍复杂，适合长期给朋友用。
- **SideStore**：一次电脑配对生成配对文件 + 手机装 WireGuard，之后可在手机端自签/续签。
- 两种都只是把「7 天重签」自动化，签名账号仍是免费 Apple ID。

### 7 天到期后怎么办

- App 图标还在但点开提示「无法验证 App / 不再可用」——这是证书过期，**不要卸载**，直接用 Sideloadly / Xcode 用同一 Apple ID、同一 Bundle ID 重新签一次覆盖安装即可，**照片数据保留**在 App 的 `Documents/Z50II Connect/` 里（卸载才会清空）。
- 如果有电脑可以用久一点，也可以一次性用付费账号签（见方案 B）。

## 方案 B：付费 Apple Developer Program（$99/年，省心）

需要有一个已付费的开发者账号（本项目没有，无法替你签）：

- **Ad Hoc**：把朋友 iPhone 的 UDID 注册到账号设备列表（每账号每年 100 台），用该账号导出带设备描述文件的签名 IPA，有效期 1 年，直接安装。
- **TestFlight**：把 App 上传 App Store Connect → 邀请朋友邮箱测试，有效期 90 天，可续发；外部测试需通过一次 TestFlight Beta 审核（通常 1–2 天）。
- 付费账号还可以启用 `NEHotspotConfiguration`（应用内加入相机 Wi-Fi）——这正是当前「手机连相机 Wi-Fi」没作为主打的原因。

## 方案 C：第三方「企业签名 / 代签」（不推荐）

淘宝/网上代签、共享企业证书容易掉签（随时失效）且有隐私风险（要传 IPA、可能注入描述文件），而且通常要钱；不建议给朋友用。

## 给朋友的一步步速查（Windows）

1. 电脑装 iTunes（+ iCloud）→ 装 Sideloadly；
2. 拿 `Z50IIConnect-unsigned.ipa`，iPhone 连电脑点信任；
3. Sideloadly 里选 IPA、填自己的 Apple ID、Start；输双重认证码；
4. iPhone：设置 → 通用 → VPN 与设备管理 → 信任开发者；
5. 开 App → 允许「本地网络」权限 → 相机连手机热点 → 连接 → 用；
6. 每 7 天到期后重复第 3 步（不用卸载，照片保留）。

## 常见问题

| 现象 | 原因 / 解决 |
| --- | --- |
| 「无法验证 App」「不受信任的开发者」 | 没去 设置 → 通用 → VPN 与设备管理 信任证书，或证书已 7 天过期，重签 |
| Sideloadly 报 `Provisioning profile` / `bundle id` 冲突 | 改 Bundle ID（加自己后缀）重试 |
| 安装后打不开、闪退 | 确认 iPhone 系统 ≥ iOS 16；重签时用同一 Bundle ID；仍不行换 AltStore/Xcode 方式 |
| 找不到相机 / 连接超时 | 确认点了「允许本地网络」、相机已连上手机热点、手机热点是 5GHz 优先；设置 → 连接医生 → 复制诊断摘要排查 |
| 照片在哪 | 「文件」App → 我的 iPhone → Z50II Connect（Pictures / Movies / Download） |
| 7 天后 App 提示过期 | 正常，免费签名有效期 7 天；重签覆盖安装即可，数据不清 |