<p align="center">
  <img src="Technotes/Images/icon_1024.png" width="128" height="128" alt="Rillink App Icon">
</p>

<h1 align="center">Rillink</h1>

<p align="center">
  A native RSS, Read Later, and Newsletter reader for macOS and iOS.
</p>

<p align="center">
  <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a>
</p>

---

> **Attribution:** Rillink is modified from [NetNewsWire](https://github.com/Ranchero-Software/NetNewsWire) by Brent Simmons and contributors, and is distributed under the original [MIT License](LICENSE).

## Features

- **Unified Collections & Redesigned Native UI**
  - Unified system collections across macOS and iOS: **Inbox**, **Newsletter**, **Unread**, **All Articles**, **Archive**, and **Trash**.
  - **macOS**: Three-mode workspace (Management 2-pane / Reading 3-pane / Focus 1-pane), minimal chrome, Quick Find, Magic Plus quick-add, inline `Aa` typography popover, reading progress bar, and three timeline densities.
  - **iOS**: Chromeless, gesture-driven interface featuring a left-swipe Contextual Action Overlay, full-width swipe-back navigation, immersive reader with `UP NEXT` continuation, and live typography controls.
- **Feed Reading**: Supports [RSS](https://cyber.harvard.edu/rss/rss.html), [Atom](https://datatracker.ietf.org/doc/html/rfc4287), [JSON Feed](https://jsonfeed.org/), and [RSS-in-JSON](https://github.com/scripting/Scripting-News/blob/master/rss-in-json/README.md).
- **Sync & Accounts**: Supports On My Mac / On My iPhone, iCloud (CloudKit), Feedbin, Feedly, Inoreader (with custom OAuth App ID / Key synced via iCloud Keychain), NewsBlur, FreshRSS, BazQux, and The Old Reader.
- **Read Later & Web Extraction**: Save web pages via Share Extensions, Magic Plus, or Shortcuts for offline reading and iCloud Inbox sync, powered by built-in HTML/WebView content extraction (`Modules/WebExtractor`, `Shared/ReadLater`).
- **IMAP Newsletter Import**: Read-only IMAP sync (with recipient filtering and iCloud Keychain credential sync between macOS and iOS) and `.eml` import with HTML cleaning and tracking-pixel removal (`Modules/EmailImporter`).
- **Cross-Platform Article Translation**: Built-in article translation (`Shared/Translation`) supporting both on-device Apple Translation and OpenAI-compatible APIs (OpenAI, DeepSeek, Google Gemini, local Ollama, etc.) with bilingual display, local caching, and optional iCloud sync.
- **Archive, Trash & Storage Management**: Offline archiving, configurable article retention, Trash auto-expiration, CloudKit auto-cleanup, and image cache management (`Shared/Storage`).
- **Custom Reading Themes**: Includes a refined `Read` article theme (`Themes/Read.nnwtheme`), additional bundled themes, and customizable typography in Light and Dark modes.

## Requirements

- **macOS**: macOS 15.0 or later
- **iOS**: iOS 18.0 or later
- **Build Environment**: Xcode with Swift 6.2

## Building

### Option 1: Personal Signing Settings (Recommended for iCloud / CloudKit builds)

Copy the example signing config and fill in your Apple Development Team ID and Organization Identifier:

```bash
cp xcconfig/PersonalSettings.xcconfig.example xcconfig/PersonalSettings.xcconfig
```

Edit `xcconfig/PersonalSettings.xcconfig` (this file is git-ignored so your Team ID is never committed):

```xcconfig
CODE_SIGN_IDENTITY[sdk=macosx*] = Apple Development
CODE_SIGN_IDENTITY[sdk=iphoneos*] = Apple Development
CODE_SIGN_IDENTITY[sdk=iphonesimulator*] = Apple Development
DEVELOPMENT_TEAM = <Your Apple Development Team ID>
CODE_SIGN_STYLE = Automatic
ORGANIZATION_IDENTIFIER = <Your Domain Name Reversed, e.g. com.example>
DEVELOPER_ENTITLEMENTS[config=Debug] = -personal
DEVELOPER_ENTITLEMENTS[config=Release] =
PROVISIONING_PROFILE_SPECIFIER =
```

### Option 2: External `SharedXcodeSettings` (Without Paid Developer Account)

You can also run `./setup.sh` or manually create `../SharedXcodeSettings/DeveloperSettings.xcconfig` next to this repository:

```xcconfig
CODE_SIGN_IDENTITY[sdk=macosx*] = Mac Developer
CODE_SIGN_IDENTITY[sdk=iphoneos*] = iPhone Developer
CODE_SIGN_IDENTITY[sdk=iphonesimulator*] = iPhone Developer
DEVELOPMENT_TEAM = <Your Team ID>
CODE_SIGN_STYLE = Automatic
ORGANIZATION_IDENTIFIER = <Your Domain Name Reversed>
DEVELOPER_ENTITLEMENTS = -dev
PROVISIONING_PROFILE_SPECIFIER =
```

Then open `Rillink.xcodeproj` in Xcode and build the `Rillink` (macOS) or `Rillink-iOS` (iOS) scheme.

*(Note: Some internal identifiers and module names are retained for compatibility with local databases, CloudKit containers, and extensions.)*

## License & Credits

Rillink is licensed under the [MIT License](LICENSE).

This project is a derivative work modified from **[NetNewsWire](https://github.com/Ranchero-Software/NetNewsWire)** (`Copyright (c) 2002-2025 Brent Simmons`). All original NetNewsWire copyright notices and license terms are preserved in [LICENSE](LICENSE).
