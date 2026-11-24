<img src="Technotes/Images/icon_1024.png" height="128" width="128" style="display: block; margin: auto;">

# Read

**Read** is a native RSS, Read Later, and Newsletter reader for macOS and iOS.

> **Attribution:** Read is modified from [NetNewsWire](https://github.com/Ranchero-Software/NetNewsWire) by Brent Simmons and contributors, and is distributed under the original [MIT License](LICENSE).

## Features

- **Feed Reading**: Supports [RSS](https://cyber.harvard.edu/rss/rss.html), [Atom](https://datatracker.ietf.org/doc/html/rfc4287), [JSON Feed](https://jsonfeed.org/), and [RSS-in-JSON](https://github.com/scripting/Scripting-News/blob/master/rss-in-json/README.md) across macOS and iOS.
- **Sync & Accounts**: Supports On My Mac / On My iPhone, iCloud (CloudKit), Feedbin, Feedly, Inoreader, NewsBlur, FreshRSS, BazQux, and The Old Reader.
- **Read Later & Web Extraction**: Save web pages via Share Extensions or iOS Shortcuts for offline reading and iCloud sync, with built-in HTML/WebView content extraction (`Modules/WebExtractor`, `Shared/ReadLater`).
- **IMAP Newsletter Import**: Read-only IMAP sync and `.eml` import with HTML cleaning (`Modules/EmailImporter`) so newsletters live cleanly alongside your feeds without modifying mail on your server.
- **Trash & Storage Management**: Configurable article retention, Trash auto-expiration, CloudKit auto-cleanup, and image cache management (`Shared/Storage`).
- **Custom Reading Theme**: Includes a refined `Read` article theme (`Themes/Read.nnwtheme`) and customizable typography.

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
DEVELOPMENT_TEAM = <Your Team ID>
CODE_SIGN_STYLE = Automatic
ORGANIZATION_IDENTIFIER = <Your Domain Name Reversed>
DEVELOPER_ENTITLEMENTS = -personal
PROVISIONING_PROFILE_SPECIFIER =
```

### Option 2: External `SharedXcodeSettings` (Without Paid Developer Account)

You can also run `./setup.sh` or manually create `../SharedXcodeSettings/DeveloperSettings.xcconfig` next to this repository:

```xcconfig
CODE_SIGN_IDENTITY[sdk=macosx*] = Mac Developer
DEVELOPMENT_TEAM = <Your Team ID>
CODE_SIGN_STYLE = Automatic
ORGANIZATION_IDENTIFIER = <Your Domain Name Reversed>
DEVELOPER_ENTITLEMENTS = -dev
PROVISIONING_PROFILE_SPECIFIER =
```

Then open `NetNewsWire.xcodeproj` in Xcode and build the macOS or iOS scheme.

*(Note: Internal Xcode target names, bundle identifier templates, and Swift module names are retained for compatibility with local databases, CloudKit containers, and extensions.)*

## License & Credits

Read is licensed under the [MIT License](LICENSE).

This project is a derivative work modified from **[NetNewsWire](https://github.com/Ranchero-Software/NetNewsWire)** (`Copyright (c) 2002-2025 Brent Simmons`). All original NetNewsWire copyright notices and license terms are preserved in [LICENSE](LICENSE).
