<p align="center">
  <img src="Technotes/Images/icon_1024.png" width="128" height="128" alt="Rillink 应用图标">
</p>

<h1 align="center">Rillink</h1>

<p align="center">
  面向 macOS 与 iOS 的原生 RSS、稍后阅读与 Newsletter 阅读器。
</p>

<p align="center">
  <a href="README.md">English</a> · <strong>简体中文</strong>
</p>

---

> **开源声明：** Rillink 基于 Brent Simmons 及贡献者开发的 [NetNewsWire](https://github.com/Ranchero-Software/NetNewsWire) 修改而成，并遵循原项目的 [MIT License](LICENSE) 开源协议发布。

## 功能特性

- **统一系统集合与全新原生界面**
  - macOS 与 iOS 统一提供六大系统集合：**Inbox（收件箱）**、**Newsletter**、**Unread（未读）**、**All Articles（全部文章）**、**Archive（归档）** 与 **Trash（废纸篓）**。
  - **macOS**：支持三模式布局（管理双栏 / 阅读三栏 / 专注单栏）、极简界面、Quick Find 快速检索、Magic Plus 快速添加、原地 `Aa` 排版调节浮层、顶部阅读进度条以及三种列表密度。
  - **iOS**：无工具栏手势驱动界面，支持左滑呼出右侧上下文操作面板（Contextual Action Overlay）、全宽右滑返回、沉浸式阅读与 `UP NEXT` 续读卡片，以及实时排版调节。
- **信息源订阅**：完整支持 [RSS](https://cyber.harvard.edu/rss/rss.html)、[Atom](https://datatracker.ietf.org/doc/html/rfc4287)、[JSON Feed](https://jsonfeed.org/) 与 [RSS-in-JSON](https://github.com/scripting/Scripting-News/blob/master/rss-in-json/README.md)。
- **多账户与同步**：支持本地账户（On My Mac / On My iPhone）、iCloud（CloudKit）、Feedbin、Feedly、Inoreader（支持自定义 OAuth App ID / Key 并通过 iCloud 钥匙串跨设备同步）、NewsBlur、FreshRSS、BazQux 与 The Old Reader。
- **稍后阅读与网页正文提取**：支持通过系统分享扩展（Share Extension）、Magic Plus 或快捷指令保存网页到 Inbox 并通过 iCloud 同步，内置 HTML/WebView 正文提取引擎（`Modules/WebExtractor`、`Shared/ReadLater`）。
- **IMAP Newsletter 导入**：支持只读模式 IMAP 同步（支持收件人过滤及 macOS/iOS 间的 iCloud 钥匙串密码同步）与 `.eml` 文件导入，自动清洗邮件 HTML 并移除追踪像素（`Modules/EmailImporter`）。
- **跨平台文章翻译**：内置文章翻译功能（`Shared/Translation`），支持端侧 Apple 原生翻译与 OpenAI 兼容接口（OpenAI、DeepSeek、Google Gemini、本地 Ollama 等），提供双语对照、本地缓存及可选 iCloud 同步。
- **归档、废纸篓与存储管理**：支持离线归档保存、可配置的文章保留策略、废纸篓自动过期清理、CloudKit 自动清理及图片缓存管理（`Shared/Storage`）。
- **自定义阅读主题**：内置精调的 `Read` 主题（`Themes/Read.nnwtheme`）及多款预设主题，支持浅色/深色模式与字体排版自定义。

## 系统要求

- **macOS**：macOS 15.0 及以上
- **iOS**：iOS 18.0 及以上
- **编译环境**：支持 Swift 6.2 的 Xcode

## 编译构建

### 方式一：个人签名配置（推荐，支持 iCloud / CloudKit）

复制签名配置示例文件，并填写你自己的 Apple Development Team ID 和组织标识符（Organization Identifier）：

```bash
cp xcconfig/PersonalSettings.xcconfig.example xcconfig/PersonalSettings.xcconfig
```

编辑 `xcconfig/PersonalSettings.xcconfig`（该文件已加入 `.gitignore`，不会被提交到 Git）：

```xcconfig
CODE_SIGN_IDENTITY[sdk=macosx*] = Apple Development
CODE_SIGN_IDENTITY[sdk=iphoneos*] = Apple Development
CODE_SIGN_IDENTITY[sdk=iphonesimulator*] = Apple Development
DEVELOPMENT_TEAM = <你的 Apple Development Team ID>
CODE_SIGN_STYLE = Automatic
ORGANIZATION_IDENTIFIER = <反向域名格式，例如 com.example>
DEVELOPER_ENTITLEMENTS[config=Debug] = -personal
DEVELOPER_ENTITLEMENTS[config=Release] =
PROVISIONING_PROFILE_SPECIFIER =
```

### 方式二：外部 `SharedXcodeSettings`（无付费开发者账号）

也可以运行 `./setup.sh`，或在本仓库同级目录手动创建 `../SharedXcodeSettings/DeveloperSettings.xcconfig`：

```xcconfig
CODE_SIGN_IDENTITY[sdk=macosx*] = Mac Developer
CODE_SIGN_IDENTITY[sdk=iphoneos*] = iPhone Developer
CODE_SIGN_IDENTITY[sdk=iphonesimulator*] = iPhone Developer
DEVELOPMENT_TEAM = <你的 Team ID>
CODE_SIGN_STYLE = Automatic
ORGANIZATION_IDENTIFIER = <反向域名格式>
DEVELOPER_ENTITLEMENTS = -dev
PROVISIONING_PROFILE_SPECIFIER =
```

完成后在 Xcode 中打开 `Rillink.xcodeproj`，选择 `Rillink`（macOS）或 `Rillink-iOS`（iOS）Scheme 即可编译运行。

*（注：为兼容本地数据库、CloudKit 容器及系统扩展，部分内部标识符与模块名沿用了既有命名。）*

## 开源许可与致谢

Rillink 基于 [MIT License](LICENSE) 开源。

本项目是基于 **[NetNewsWire](https://github.com/Ranchero-Software/NetNewsWire)**（`Copyright (c) 2002-2025 Brent Simmons`）修改的衍生作品，原项目的所有版权声明与许可条款均完整保留在 [LICENSE](LICENSE) 中。
