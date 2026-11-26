# Rillink iOS 产品与 UI/UX 设计系统及落地规格（V1.0）

> **核心理念：`Content First, Chromeless UI, Gesture-Driven Actions.`**  
> 本文档以 `Rillink iOS 产品与 UI/UX 设计规范 V1.0` 为基准，结合当前 `Rillink for macOS` 的实际视觉实现（配色、字体层级、低饱和线性图标、正文排版、Archive 离线持久化与 Trash 生命周期），定义 **Rillink for iOS** 的视觉体系、三层导航、全局手势与统一右侧菜单（Contextual Action Overlay）的完整实现映射。

---

## 1. 设计对齐：macOS 实际实现 × iOS 交互范式

| 维度 | Rillink macOS 实际实现 | Rillink iOS V1.0 实现 |
|---|---|---|
| **导航结构** | 三栏工作区（Sidebar / Timeline / Detail） | 单栏三层导航（Home → Timeline → Reader）+ 辅助 View Feeds |
| **Chromeless** | 极简页面头 + Magic Plus | 零常驻导航栏、零底部工具栏、零 Tab Bar、零 Magic Plus |
| **系统集合** | Inbox / Newsletter / Unread / All Articles / Archive / Trash | 完全一致的六大正交集合，共享 `SmartFeedsController` 与语义图标 |
| **订阅组织** | 左侧树状展开文件夹 | 首页 `FOLDERS` 纯文字扁平列表（无图标、无箭头、无分割线）；点击进聚合列表，长按/菜单进 `View Feeds` |
| **文章列表** | Minimal / Comfortable / Editorial，无未读圆点 | `Standard`（默认，标题 + 元数据 + 2 行摘要 + 60pt 缩略图）与 `Compact`（标题 + 元数据），无未读圆点、无分割线 |
| **阅读状态** | 仅文字明度区分，字重/字号不变 | 仅文字颜色区分（`#292E35`/`#E9EBEF` ↔ `#858D99`/`#858A94`），`250ms` 柔和色彩过渡 |
| **正文渲染** | `Read.nnwtheme` + `stylesheet.css`（正文 Light `#000000` / 字重 500 / Dark `#24262B`） | 完全复用共享 HTML/CSS 与实时排版变量（`--rillink-font/size/lh/padding`），内置 `UP NEXT` 续读预览卡 |
| **操作呼出** | 悬停按钮、右键、快捷键、Magic Plus | 全局左滑三点展开指示器 + 松手呼出右侧 `Contextual Action Overlay`；条目 450ms 长按呼出同套右侧上下文菜单 |
| **离线归档与回收站** | `ArchiveStorage` 独立离线正文+图片；`TrashRetentionManager` 软删除 | 共享同一套 `ArchiveStorage` 与 `TrashRetentionManager` |

---

## 2. 核心视觉 Tokens（`Shared/DesignTokens.swift` `#if os(iOS)`）

- **Light Mode**：Canvas `#FFFFFF` / Secondary `#F5F5F7` / Unread `#292E35` / Read `#858D99` / Metadata `#87919F` / Overlay `#E8EAED` / Menu Row `#FAFAFB` / Accent `#3984E9`
- **Dark Mode**：Canvas `#24262B` / Secondary `#2C3037` / Unread `#E9EBEF` / Read `#858A94` / Metadata `#929AA6` / Overlay `#30343B` / Menu Row `#383C44` / Accent `#6098E9`
- **5% 系统集合语义色**：Inbox `#5199DB` · Newsletter `#A497CC` · Unread `#E1A53E` · All Articles `#8BAABB` · Archive `#8AB39E` · Trash `#A4ACB6`

---

## 3. 代码落地映射

| 设计模块 | 源码位置 | 核心职责 |
|---|---|---|
| **跨平台 Tokens & 偏好** | [Shared/DesignTokens.swift](file:///Users/yorkson/opt/NetNewsWire_mod/Shared/DesignTokens.swift), [iOS/AppDefaults+iOS.swift](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/AppDefaults+iOS.swift) | Light/Dark 配色、Dynamic Type 字体、手势/菜单尺寸、`Standard/Compact`、Start Page、Accent Color、阅读进度持久化 |
| **六大系统集合与图标** | [Shared/SmartFeeds/SmartFeedsController.swift](file:///Users/yorkson/opt/NetNewsWire_mod/Shared/SmartFeeds/SmartFeedsController.swift), [Shared/SmartFeeds/SystemCollectionDelegates.swift](file:///Users/yorkson/opt/NetNewsWire_mod/Shared/SmartFeeds/SystemCollectionDelegates.swift), [Shared/Assets.swift](file:///Users/yorkson/opt/NetNewsWire_mod/Shared/Assets.swift) | 统一 macOS 与 iOS 的 `Inbox / Newsletter / Unread / All Articles / Archive / Trash` 与低饱和线性图标 |
| **全局手势与三点指示器** | [iOS/RillinkUI/Core/MenuGestureState.swift](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/RillinkUI/Core/MenuGestureState.swift), [iOS/RillinkUI/Core/MenuGestureIndicatorView.swift](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/RillinkUI/Core/MenuGestureIndicatorView.swift), [iOS/RillinkUI/Core/RillinkGestureContainerViewController.swift](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/RillinkUI/Core/RillinkGestureContainerViewController.swift) | 左滑位移 + 橡皮筋阻尼 + 3 圆点依次拉伸为 3 竖线 + 阈值 Light Haptic + 松手回弹；全宽右滑交互式返回 |
| **统一右侧菜单（CAO）** | [iOS/RillinkUI/Core/ContextualActionOverlayView.swift](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/RillinkUI/Core/ContextualActionOverlayView.swift) | 半透明柔化背景、右对齐文字与右侧线性图标、20–40ms 分组错峰进场、左下角 `×`/`‹`、右滑返回/关闭、二级菜单与实时 `Display` 排版面板 |
| **Chromeless Home & View Feeds** | [iOS/RillinkUI/Home/RillinkHomeViewController.swift](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/RillinkUI/Home/RillinkHomeViewController.swift), [iOS/RillinkUI/Home/RillinkViewFeedsViewController.swift](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/RillinkUI/Home/RillinkViewFeedsViewController.swift), [iOS/RillinkUI/Home/RillinkEditFoldersViewController.swift](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/RillinkUI/Home/RillinkEditFoldersViewController.swift) | 无工具栏首页、纯文字 `FOLDERS`、下拉刷新、450ms 长按菜单、首次手势提示、View Feeds 订阅源页、文件夹排序与安全删除 |
| **Chromeless Timeline & Search** | [iOS/RillinkUI/Timeline/RillinkTimelineViewController.swift](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/RillinkUI/Timeline/RillinkTimelineViewController.swift), [iOS/RillinkUI/Timeline/RillinkTimelineCell.swift](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/RillinkUI/Timeline/RillinkTimelineCell.swift), [iOS/RillinkUI/Timeline/RillinkSearchViewController.swift](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/RillinkUI/Timeline/RillinkSearchViewController.swift) | 34pt 大标题、日期/来源分组、`Standard`/`Compact`、明度区分已读、取消行内左滑、多选操作条、全局/集合搜索 |
| **沉浸式 Reader & 固定队列** | [iOS/RillinkUI/Reader/ReadingSession.swift](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/RillinkUI/Reader/ReadingSession.swift), [iOS/RillinkUI/Reader/RillinkReaderViewController.swift](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/RillinkUI/Reader/RillinkReaderViewController.swift), [iOS/Resources/main_ios.js](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/Resources/main_ios.js) | 默认全屏沉浸阅读、Archive 离线正文优先、实时 `Display` 排版、`UP NEXT` 续读卡片、WKWebView 横向滚动/选字手势冲突协调 |
| **协调器与设置体系** | [iOS/RillinkUI/Coordinator/RillinkAppCoordinator.swift](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/RillinkUI/Coordinator/RillinkAppCoordinator.swift), [iOS/Settings/SettingsView.swift](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/Settings/SettingsView.swift), [iOS/SceneDelegate.swift](file:///Users/yorkson/opt/NetNewsWire_mod/iOS/SceneDelegate.swift) | 全页面动态菜单分发、深链/通知/启动页恢复、分组式 Settings |
