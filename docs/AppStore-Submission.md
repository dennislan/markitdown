# App Store 提审清单（仓库外事项）

> 本清单覆盖**无法在代码仓库内完成**的 App Store 上架事项，需开发者在 Apple Developer Portal / App Store Connect / 本地命令行逐项完成。
>
> 代码侧已就绪的（沙盒 entitlements、8 语言本地化、App Store 元数据键）已在 `MarkItDown.entitlements`、`Localizable.xcstrings`、8 个 `InfoPlist.strings`、`Info.plist` 中落地，本清单不再重复。

## 应用事实（核对用）

| 项目 | 值 |
|------|-----|
| Bundle ID | `com.dennis.markitdown` |
| 显示名称 | MarkItDown（8 语言一致，见本地化资源） |
| 版本 / Build | 1.0 (1) |
| 最低系统 | macOS 13.0 (Ventura) |
| 类别 | 生产力（`public.app-category.productivity`） |
| 支持语言 | en, zh-Hans, zh-Hant, ja, ko, fr, de, es（共 8 种） |
| 版权 | © 2026 MarkItDown. Wraps Microsoft MarkItDown (MIT). |

---

## 1. 开发者账号 / 证书 / App ID / Provisioning

- [ ] Apple Developer Program 账号（个人或组织）已激活，年费有效。
- [ ] 注册 App ID：`com.dennis.markitdown`，确认 **无 App Sandbox 相关 capability 冲突**（本应用启用 App Sandbox + Network Client）。
- [ ] 生成 **Distribution 证书**（Apple Distribution）并下载到本机钥匙串。
- [ ] 创建 **Distribution Provisioning Profile**（App Store 类型，匹配上述 App ID 与证书），或确认 Xcode 自动签名可解析。
- [ ] Xcode → Signing & Capabilities 中选择 Team 与显式/自动 provisioning；`MarkItDown.entitlements` 保持 `com.apple.security.app-sandbox: true` 与 `com.apple.security.network.client: true` 不变。
- [ ] 本地验证：`xcodebuild archive` 成功且产物签名正确（`codesign -dv` 显示 Distribution 证书）。

## 2. 公证（Notarization）

- [ ] 使用 App Store Connect API Key（或 Apple ID 双因素）配置 `notarytool` 凭据。
- [ ] Release archive / export 后执行：
  ```bash
  xcrun notarytool submit <MarkItDown.zip> --key-id <KEY_ID> --issuer <ISSUER> --key <AUTH_KEY.p8> --wait
  xcrun stapler staple <MarkItDown.app>
  ```
- [ ] 验证：`xcrun stapler validate <MarkItDown.app>` 返回 success。
- [ ] 注：MAS 分发最终以 App Store Connect 审核通过为准，公证非上架硬性前提，但建议先跑通以尽早暴露签名/能力问题。

## 3. App Store Connect 应用记录与元数据（8 语言逐项）

- [ ] 在 App Store Connect 创建应用，选择 Bundle ID `com.dennis.markitdown`，主语言 `English (U.S.)`。
- [ ] 上传 Build（Xcode Organizer → Distribute App → App Store Connect）。
- [ ] 为 **8 种语言**（en / zh-Hans / zh-Hant / ja / ko / fr / de / es）分别填写：
  - 名称（≤30 字符；建议与显示名一致：MarkItDown）
  - 副标题（≤30 字符）
  - 描述（≤4000 字符）
  - 关键词（≤100 字符，逗号分隔；仅 en 必填，其余语言可留空）
  - 推广文本（≤170 字符）
- [ ] 截图：**逐语言**上传，尺寸满足 1280×800（横屏）或 1280×960 / 1920×1080 / 2560×1440 等 App Store 要求尺寸，覆盖主界面、文件列表、转换预览、设置页。
- [ ] 上传 1024×1024 **Marketing Icon**（PNG，无透明通道，无 alpha）。
- [ ] 版本页填妥“App Review 信息”（联系邮箱、联系电话）与“审核备注”（见第 6 节）。

## 4. App Privacy 标签

- [ ] App Store Connect → App Privacy 填写隐私细节，按实际情况勾选：
  - 本应用**不收集**任何数据（文件内容在本地由 Python 运行时 / Vision 处理）。
  - 可选 LLM 图像描述功能使用用户自配 API Key，密钥存于 Keychain，仅由用户主动调用时发往用户指定的服务商；按实际服务商数据流向如实申报。
- [ ] 若勾选“不收集数据”，确认无 Analytics/崩溃上报 SDK 被引入（当前仓库无第三方统计库）。

## 5. 出口合规与法律

- [ ] 出口合规：本应用仅内嵌 MIT 许可的开源组件（Microsoft MarkItDown），无加密导出限制；按 Apple 问卷实际情况选择（通常选“不包含加密”）。
- [ ] EULA：确认使用 Apple 标准 EULA，或上传自定义许可（需覆盖 MIT 组件的署名义务）。
- [ ] 第三方署名：MarkItDown 为 MIT 许可，建议在“关于”或说明页保留版权与许可声明（`NSHumanReadableCopyright` 已含 "Wraps Microsoft MarkItDown (MIT)."）。

## 6. 审核备注（App Review Notes）

在提交审核的备注中说明以下内容，降低误判风险：

- [ ] 应用为**文件格式转换工具**：拖入 PDF / Word / Excel / PPT / 图片 / 音频等，输出 Markdown。
- [ ] 转换由**应用内嵌 Python 运行时**（打包为静态资源）驱动，**无运行时下载、无远程代码执行、无 JIT**。
- [ ] 扫描型 PDF 的 OCR 走 **macOS 本地 Vision 框架**（`VNRecognizeTextRequest`），不上传内容。
- [ ] LLM 图像描述为**可选功能**，需用户自行在设置中配置 API Key（存 Keychain），非核心路径。
- [ ] 网络权限（Network Client）仅用于上述用户自配的 LLM 服务调用；文件内容默认不离开本机。
- [ ] 提供测试用示例文件类型说明（或说明转换需用户自行准备文件）。

---

## 完成门槛

- [ ] 上述 6 类事项全部完成并核对。
- [ ] 8 语言元数据在 App Store Connect 逐项可见。
- [ ] 审核提交后通过 App Review（或按反馈修订后重提）。

> 末尾说明：以上均为**仓库外事项**，需开发者在 App Store Connect / 开发者门户 / 本地命令行完成；代码仓库不包含团队签名、公证脚本或 App Store Connect 凭据。
