# Rillink macOS 设计系统与交互规格文档（V1.0）

> **核心理念：`Quiet Interface, Focused Reading.`**  
> 本文档融合了 Things 3 的视觉克制与连续性动效、Reeder 的高效信息浏览与多栏切换、Unread 的出版级文字排版与沉浸阅读、GoodLinks 的离线稍后读能力，以及 Rillink 当前基于 NetNewsWire（AppKit）的工程底座，定义 **Rillink for macOS** 的完整设计系统、信息架构、组件规格、动效参数与落地映射。

---

## 1. 产品定位与设计边界

Rillink 是一款面向 Apple 生态的原生个人阅读器，将 **RSS 订阅**、**网页稍后读（Inbox）**、**Newsletter 邮件订阅** 与 **长期离线归档（Archive）** 统一于同一套低视觉噪声的阅读空间。

### 1.1 参考标杆与吸收维度

| 参考产品 | 借鉴核心 | 在 Rillink macOS 中的体现 |
|---|---|---|
| **Things 3** | 95% 中性色 + 5% 语义色、自然层级、留白节奏、Magic Plus 形变、连续性动效 | 极简左侧栏、无干扰列表、大标题、按需浮现控件、Magic Plus 快速导入浮层、键盘优先 |
| **Reeder Classic / 2024** | 高效 RSS 扫描、动态多栏切换、触控板手势、弱化 Chrome | 双栏管理 ↔ 三栏阅读 ↔ 单栏专注平滑切换、触控板滑动操作、柔化分栏边界 |
| **Unread for Mac** | 出版级排版、明度对比克制、主题一致性 | 标题与正文优先的空间分配、无圆点文章列表、Dusk/Dark 低刺眼深色阅读体验 |
| **GoodLinks** | 离线网页解析、干净的稍后读队列 | Inbox 统一承载主动导入的网页链接，正文与图片本地提取 |
| **NetNewsWire（当前底座）** | 成熟原生 AppKit 性能、RSS/Atom/JSON 解析、OPML、CloudKit/多账户同步 | 复用底层引擎、同步架构与 `Read.nnwtheme` 排版底子，重塑上层 UI 与交互系统 |

### 1.2 明确的非目标（保持克制）

为避免把阅读变成任务管理或重型知识库，V1.0 **明确不引入**以下功能：
- 不引入 `Today`、`Upcoming`、阅读计划、阅读目标或打卡统计；
- 不引入 `Tags` 标签体系与自定义 `Collections`；
- 不设独立的 `Read Later`（统一由 **Inbox** 承担）与 `Favorites / Starred`（长期保存统一由 **Archive** 承担）；
- 不在 V1.0 引入 AI 摘要、高亮批注管理或复古拟物底部状态栏。

---

## 2. 信息架构（Information Architecture）

### 2.1 侧栏导航结构

侧栏严格分为两大区域：**六个系统集合** + **RSS 订阅管理区（Subscriptions）**。

```text
Rillink
├── Inbox           (8)   # 主动导入的网页链接（稍后读）
├── Newsletter     (12)   # 邮箱接收的 Newsletter（未配置邮箱时自动隐藏）
├── Unread         (86)   # 全来源未读聚合
├── All Articles          # 全部未删除文章（可在设置中隐藏）
├── Archive               # 主动长期离线保存的文章
└── Trash                 # 软删除回收站（默认 30 天自动清除）

Subscriptions
├── ▾ Design       (24)
│   ├── Linear      (8)
│   ├── Apple Dev  (10)
│   └── Design Notes (6)
├── ▸ Science      (18)
├── ▸ Technology   (16)
└── ▸ Independent Blogs (8)

[ + Add Subscription ]          [ ⚙︎ ]   ← 侧栏底部极轻辅助条
```

### 2.2 系统集合定义与显示规则

| 集合 | 数据来源 / 查询条件 | 显示规则 | 核心行为 |
|---|---|---|---|
| **Inbox** | `sourceType == .link && deletedAt == nil` | 始终显示 | 承载所有主动保存的网页链接；阅读后默认保留，不自动移除 |
| **Newsletter** | `sourceType == .email && deletedAt == nil` | 配置 IMAP 邮箱后显示 | 统一清洗邮件 HTML 表格与追踪像素，呈现一致阅读体验 |
| **Unread** | `isRead == false && deletedAt == nil` | 始终显示 | 跨 RSS / Inbox / Newsletter 的未读总览，支持来源筛选 |
| **All Articles** | `deletedAt == nil` | 默认显示，可在设置中隐藏 | 展示所有未删除文章；隐藏仅影响侧栏入口，不影响数据 |
| **Archive** | `archivedAt != nil && deletedAt == nil` | 始终显示 | 独立持久化正文与图文资源，永不自动过期；显示篇数与磁盘占用 |
| **Trash** | `deletedAt != nil` | 始终显示 | 软删除保护区；支持单篇/批量恢复、永久删除、清空与自动清理 |

### 2.3 集合关系（非互斥视图模型）

系统集合并非互斥文件夹，而是同一 `Article` 实体基于 **来源（Source）× 阅读状态（Read）× 归档属性（Archive）× 删除状态（Trash）** 的正交视图：

| 用户操作 | 所属集合变化（以一条导入的网页链接为例） |
|---|---|
| 导入链接 | `Inbox`、`Unread`、`All Articles` |
| 打开并阅读 | `Inbox`、`All Articles`（从 `Unread` 移出） |
| 执行归档（`E`） | `Inbox`、`All Articles`、`Archive`（不改变来源） |
| 重新标为未读（`M`） | `Inbox`、`Unread`、`All Articles`、`Archive` |
| 删除（`⌫`） | 仅在 `Trash`（暂时从包括 `Archive` 在内的其他视图隐藏） |
| 从 Trash 恢复 | 完整恢复删除前的来源、已读状态与归档属性 |

---

## 3. 设计原则与 Design Tokens

### 3.1 七项核心视觉原则

1. **Typography First**：将窗口 80% 以上的视觉重心让渡给标题、元数据和正文排版。
2. **Color over Icons**：**彻底移除文章标题左侧的未读圆点、复选框与星标占位**，仅通过文字明度表达未读/已读。
3. **Whitespace over Dividers**：文章之间以垂直留白与时间分组标题（`Today`、`Yesterday`、`This Week`、月份）分隔，取消常驻行间实线。
4. **Motion over Indicators**：通过文字明度渐变、列表平滑补位、双栏/三栏连续过渡与 Magic Plus 形变传递状态变化。
5. **Actions on Demand**：默认隐藏文章行操作按钮与筛选条，在悬停、滑动、选中或快捷键触发时按需呈现。
6. **95% Neutral / 5% Semantic**：画布、侧栏与列表基底严守中性色，语义色仅用于侧栏集合图标、滑动意图和极少量主交互反馈。
7. **Native macOS Craft**：尊重 AppKit 原生窗口行为、系统滚动物理、菜单栏、多选（`Shift` / `⌘`）与 `Reduce Motion`。

### 3.2 颜色系统（Color Tokens）

#### 基础中性色与交互色

| Token | Light Mode | Dark Mode | 用途 |
|---|---|---|---|
| `surface.canvas` | `#FFFFFF` | `#24262B` | 主内容画布（2 栏列表背景、正文阅读背景） |
| `surface.listPane` | `#FAFAFB` | `#272A30` | 3 栏阅读模式下中间文章列表底色（微弱层次区分） |
| `surface.sidebar` | `#F3F4F6` | `#2C3037` | 左侧导航栏底色（可叠加原生 `.sidebar` 材质微透） |
| `surface.selection` | `#E9EDF3` | `#414751` | 侧栏与文章列表圆角选中底色 |
| `surface.hover` | `rgba(41, 46, 53, 0.04)` | `rgba(233, 235, 239, 0.05)` | 行与轻量控件悬停底色 |
| `border.hairline` | `#E7E9ED` | `rgba(255, 255, 255, 0.08)` | 栏间 1px（Retina 下 0.5pt）极淡分隔线 |
| `text.primary` | `#292E35` | `#E9EBEF` | 未读文章标题、页面大标题、正文主文字 |
| `text.secondary` | `#68707C` | `#B5BBC4` | 文章摘要、副标题、辅助说明 |
| `text.read` | `#858B95` | `#858A94` | 已读文章标题（字号、字重、位置完全不变，仅降明度） |
| `text.metadata` | `#818996` | `#929AA6` | 来源名称、相对时间、阅读时长、未读计数 |
| `accent.action` | `#3984E9` | `#6098E9` | 主交互聚焦、链接、Magic Plus 按钮、选中筛选态 |

#### 语义导航色与手势色（5% 语义色）

| Token | Hex | 用途 |
|---|---|---|
| `semantic.inbox` | `#518FCE` | Inbox 图标与来源识别 |
| `semantic.newsletter` | `#A08BC6` | Newsletter 图标与来源识别 |
| `semantic.unread` | `#DFA846` | Unread 集合图标 |
| `semantic.all` | `#7C9CB2` | All Articles 集合图标 |
| `semantic.archive` | `#77A78B` | Archive 图标、向左滑动「归档」反馈、归档成功提示 |
| `semantic.trash` | `#9CA2AB` | Trash 导航图标 |
| `gesture.readToggle` | `#7D9FC5` | 向右滑动「已读 / 未读」反馈底色 |
| `gesture.delete` | `#D68787` | 向左滑动「删除」反馈底色 |

### 3.3 字体层级（Typography Scale — macOS）

主字体族：`-apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif`；展示大标题使用 `SF Pro Display`；阅读正文支持切换系统无衬线或衬线（`New York` / `Songti SC`）；未读计数与时间使用 `monospacedDigitSystemFont`（`tabular-nums`）。

| Role Token | 字号 | 字重 | 行高 | 字距 / 细节 |
|---|---|---|---|---|
| `type.pageTitle` | `30–34 pt`（默认 `30 pt`） | Bold (`700`) | `1.18` | `-0.02em`，仅在双栏管理模式顶部使用 |
| `type.sectionHeader` | `12 pt` | Semibold (`600`) | `1.3` | 列表时间分组（`Today` / `Yesterday`）与侧栏分区头 |
| `type.sidebarItem` | `13.5 pt` | Regular (`450`, 选中不加粗) | `1.35` | 选中态仅改变圆角底色避免字宽浮动；图标间距 `8 pt` |
| `type.listTitle` | `15 pt`（范围 `14–16 pt`） | **Medium (`500`)** | `1.38` | 未读/已读保持同一字重，仅颜色过渡 |
| `type.listMeta` | `12 pt`（范围 `11–12 pt`） | Regular (`400`) | `1.35` | 修正旧版 Bold 倒挂问题，退居次层 |
| `type.listSummary` | `13 pt`（范围 `12–13 pt`） | Regular (`400`) | `1.48` | 最多 2 行截断，仅在 Comfortable/Editorial 显示 |
| `type.readerTitle` | `30 pt`（范围 `28–36 pt`） | Bold (`700`) | `1.22` | `-0.02em`，`text-wrap: pretty` |
| `type.readerBody` | `18 pt`（范围 `17–20 pt`） | Regular (`400`) | `1.65`（`1.55–1.75`） | 最大阅读行宽 `38–46 em`（默认 `42 em`），CJK 自动留隙 |

### 3.4 间距、圆角与阴影（Spacing, Radius & Elevation）

- **基础栅格**：`4 pt`（常用步进 `4 / 8 / 12 / 16 / 20 / 24 / 32 pt`）
- **列表水平内边距**：双栏管理模式 `28–32 pt`（内容区居中最大宽度约 `760–840 pt`，避免超宽屏单行文字过长）；三栏阅读模式 `16–20 pt`
- **文章行垂直间距**：Minimal `8–10 pt` / Comfortable `12–14 pt` / Editorial `18–20 pt`
- **圆角**：
  - 侧栏与列表选中底色：`8 pt`（inset `8–10 pt` 悬浮圆角选中，取代通栏矩形高亮）
  - 缩略图与 Editorial 封面图：`8 pt`
  - Popover / Magic Plus 菜单 / Quick Entry 卡片：`12 pt`
  - 筛选胶囊：`999 pt`
- **阴影（克制使用，仅用于真正浮起层）**：
  - 浮层 Popover / Quick Entry：`0 12px 32px rgba(0,0,0,0.14), 0 2px 8px rgba(0,0,0,0.06)` + `1px` 极淡内描边
  - Magic Plus FAB：`0 6px 18px rgba(57,132,233,0.28)`（Light）/ `0 6px 20px rgba(0,0,0,0.42)`（Dark）

---

## 4. macOS 三种核心布局模式与状态流转

```text
[ Management 双栏管理 ]  ── 点击文章 / Return ──▶  [ Reading 三栏阅读 ]  ── ⌘⇧F / Focus ──▶  [ Focus 专注阅读 ]
       ▲                                                │                                        │
       └──────────── Esc / 点击 ‹ 收起阅读区 ────────────┘◀────────────── Esc / ⌘⇧F ──────────────┘
```

### 4.1 Management（双栏管理模式）
- **构成**：`Sidebar (200–240 pt, 默认 216 pt)` + `Article List (自适应，内文最大阅读列宽 820 pt 居中对齐)`。
- **顶部结构与光学左对齐基线**：摒弃传统 11 按钮工具栏，改为页面内联大标题（如 `All Articles`）配右侧极轻工具组（`Search ⌘K`、`筛选未读条目`、`Density`）。常规视图**不显示**冗余的 `X articles · Y unread` 副标题计数（仅在 `Archive` 显示磁盘占用、在 `Trash` 显示自动清理提示）。整列遵循严格的光学左对齐基线：
  - **页面大标题**：双栏管理模式下，以大标题图标的**可见图形左边缘**对齐主文字基线（抵消 SVG 内部透明边距）；切换到三栏阅读模式时，图标平滑缩放淡出并归零宽度（`360ms`），同时标题字号从 `30pt` 缩小至 `18pt` 并自然滑贴至主文字基线。
  - **来源筛选胶囊（方案 A · 光学外扩）**：`All / RSS / Inbox / Newsletter` 以**文字左边缘**对齐 `Today` 与文章标题基线，选中态胶囊底色向左微外扩 `10pt`，与文章选中态圆角灰底向左外扩 `12pt` 的视觉语言保持完全一致。
- **统一弹窗与下拉控件语言**：列表排序（`Newest first` 等）及设置窗口中的所有下拉选择器统一采用原生克制风格的轻量圆角触发器（配低饱和双向/小号箭头图标）与毛玻璃圆角浮层菜单（带 `✓` 勾选态），与 `Aa` 浮层及 `Magic Plus` 保持完全一致的视觉语言。
- **适用场景**：每日快速扫描大量 RSS 标题、按来源筛选 Unread、整理 Archive 与 Trash。

### 4.2 Reading（三栏阅读模式）
- **构成**：`Sidebar (180–210 pt)` + `Article List (280–360 pt, 默认 310 pt, 底色 surface.listPane)` + `Reader (min 460 pt, 弹性铺满, 底色 surface.canvas)`。
- **视觉过渡**：点击文章后，列表标题区平滑缩小为紧凑单行头，右侧阅读区以 `360ms` 连续动画展开，列表保持原选中项定位。
- **阅读区顶部极简工具条**：左侧仅放「返回管理模式 `‹`」与「专注模式」按钮；右侧按需提供 **已读/未读圆点切换按钮**（未读为实心圆点、已读为空心圆环，无文字宽度跳动）、`Archive`（归档/已归档状态）、`Aa` 排版浮层、`Trash`。切换未读/归档等文章状态时**必须原地更新控件与列表行状态，严禁重载阅读区正文或触发入场闪烁**。默认采用高透明度或滚动时弱化，避免抢占正文视线。

### 4.3 Focus（纯文章专注模式）
- **构成**：仅保留 `Reader`，Sidebar 与 Article List 平滑收拢（`340ms`），正文维持 `42 em` 舒适阅读宽并居中，留出宽裕纸面留白。
- **顶部微交互**：窗口最顶部提供 `2px` 细微阅读进度条；鼠标移至顶部时浮现退出专注 / `Aa` / 归档 / 上下篇切换；按 `Esc` 或 `⌘⇧F` 立刻回到三栏阅读。

---

## 5. 核心组件与交互规格

### 5.1 文章列表（Article List）
- **统一左对齐结构**（无未读圆点、无左侧 Checkbox）：
  1. **文章标题**（`Medium 15pt`，未读 `text.primary`，已读 `text.read`）
  2. **元数据行**（`Regular 12pt`，`text.metadata`）：`来源名 · 相对时间 · 预计阅读时长`（Trash 视图显示 `来源 · 删除时间 · 剩余天数`）
  3. **可选摘要**（`Regular 13pt`，`text.secondary`，最多 2 行）
  4. **缩略图 / 大图**：Comfortable 放右侧 `72×54 pt`（圆角 `8 pt`）；Editorial 放标题上方 `16:9` 宽图。
- **三种显示密度**：
  - **Minimal**：标题 + 单行元数据，无摘要无图，极致扫描效率。
  - **Comfortable（默认）**：标题 + 元数据 + 2 行摘要 + 右侧可选缩略图。
  - **Editorial**：上方大图 + 标题 + 元数据 + 摘要，适合设计与视觉类订阅。
- **已读状态、筛选未读与延迟移除规则**：
  - 在 `All Articles`、`Inbox`、`Newsletter`、`Archive`、单个 RSS 订阅中：标为已读后条目**原地保留**，仅标题颜色经 `300ms ease-out` 柔和过渡为 `text.read`（原地更新样式，不重建整行、不闪烁）。
  - 在 `Unread` 集合中：打开阅读时立即将标题柔和淡化，但**不立刻跳走**；当切换至另一篇文章或退出阅读时，再执行 `240ms` 淡出 + 高度收缩平滑补位，防止阅读中列表抖动。
  - **中栏「筛选未读」与「来源筛选」动效及联动规则**：
    1. **列表侧例外保护**：开启筛选未读后隐藏列表中的已读条目；**但若当前已有条目处于选中状态，即使该条目已读也不隐藏**，直至切换选中或取消选中后再平滑移除。
    2. **左侧栏联动**：开启筛选未读时，同步**平滑隐藏左侧 `Subscriptions` 中未读数为 0 的订阅源及空文件夹**（当前正在浏览的选中订阅源/文件夹保留不突兀消失）。
    3. **筛选过渡动效**：切换来源筛选（`All / RSS / Inbox / Newsletter`）或切换未读筛选时，隐藏条目执行淡出收缩（`200ms`），保留条目通过连续位移（FLIP）平滑补位，新出现条目轻柔淡入上浮（`220ms`），避免整列表生硬闪切。
  - **删除后的选中保持规则（防止阅读窗口跳转）**：
    - 删除当前选中文章时，**不退回双栏管理模式、不关闭阅读区**；列表自动选中**上一条**（`index - 1`）；若删除的是列表第一条（`index == 0`），则自动选中**下一条**（原第二条）；仅当当前列表彻底清空时才进入空状态。Trash 中的恢复/永久删除遵循相同邻近选中逻辑。
- **左侧 `Subscriptions` 展开与收起动效**：
  - `Subscriptions` 分区头与各 RSS 文件夹均支持点击展开/收起，通过原地切换布局状态触发 `240ms ease-out` 高度展开、透明度过渡与箭头 `90°` 旋转动画，避免全量重载导致的动效丢失。
- **按需操作（Hover & Swipe）**：
  - **鼠标悬停**：延迟 `55ms` 后在行右上角淡入（`120ms`）3 个轻图标：`标为已读/未读 (M)`、`归档 (E)`、`删除 (⌫)`。
  - **触控板双指滑动**：右滑露出 `#7D9FC5` 切换已读/未读；左滑露出 `#77A78B` 归档与 `#D68787` 删除。

### 5.2 Magic Plus（统一内容导入入口）
- **位置与形态**：窗口右下角（管理模式与列表区）圆形浮动按钮，默认展示 `+`。支持快捷键 `⌘N` 或侧栏底部 `+ Add Subscription` 联动。
- **形变与上下文感知（融合 Things 3 / 60fps.design）**：
  - 点击后 `+` 旋转 `45°` 变为 `×`（`280ms` 轻阻尼弹簧），向上平滑展开圆角毛玻璃菜单卡片：
    1. **Save a Link**（在 Inbox 视图高亮置顶）→ 展开原位 Quick Save 卡片，自动检测剪贴板 URL，回车即刻收拢卡片并在列表中插入新条目、后台抓取正文。
    2. **Add Subscription**（在 Subscriptions 视图高亮置顶）→ 自动发现网站 RSS/Atom Feed 并选择目标文件夹。
    3. **New Folder** → 快速创建 RSS 订阅文件夹。
    4. **Newsletter Setup** → 打开邮箱/IMAP 配置面板。

### 5.3 文章阅读器与 `Aa` 排版浮层
- **统一正文清洗**：无论来自 RSS HTML、Readability 网页解析还是 IMAP Newsletter 邮件，全部归一化为同一阅读器 DOM 结构（沿用并增强 `Themes/Read.nnwtheme/stylesheet.css`）。
- **`Aa` Popover**（类似 Things 深色/浅色轻浮层）：
  - 字体选择：`SF Pro（无衬线）` / `New York（衬线）`
  - 字号调节：`16 pt` – `22 pt`（实时平滑调整，不重载网页）
  - 行高调节：`紧凑 1.55` / `标准 1.65` / `宽松 1.75`
  - 阅读宽度：`窄 36em` / `标准 42em` / `宽 48em`
  - 外观模式：`跟随系统` / `浅色` / `深色`

### 5.4 Archive 持久化、Trash 生命周期与多面板 Settings
- **Archive 存储隔离**：归档不是简单的数据库布尔字段，触发归档时将 **解析正文 HTML + 本地下载的图片资源 + 元数据（可选原 HTML/EML）** 写入独立的 `Archive Storage` 目录，与可清理的 `Article Cache` 物理隔离。
  - 归档状态机：`unarchived → saving（微弱进度）→ archived（离线可用） / failed（提供一键重试）`。
  - Archive 顶部展示统计：`128 saved articles · 248 MB on disk`，支持按 `Recently saved`（归档时间）排序与按来源筛选。
- **Trash 软删除与自动过期策略**：
  - 默认策略（均可在 Settings → `Storage` 自定义）：RSS 未读永久保留、RSS 已读 90 天清理（不进 Trash）、Inbox 与 Newsletter 不自动清理、Archive 永不过期、Trash 30 天后永久清除并同步释放对应归档资源。
- **macOS 原生多面板设置窗口（Settings — 与现有工程能力 1:1 对齐）**：
  - 延续经典 macOS Preferences 顶部图标分页栏架构，基于 Rillink 实际功能收敛为 **6 个顶部面板**：
    1. **General**：默认浏览器、定时刷新间隔与启动时刷新、侧栏未读数显示方式（数字 / 圆点 / 隐藏）、是否显示 `All Articles`、后台打开链接。
    2. **Appearance**：外观模式（跟随系统 / 浅色 / 深色）、文章列表密度（Minimal / Comfortable / Editorial）、正文主题（`Read` / `Sepia` 等，支持打开主题目录）、灰度订阅源图标、减弱动态效果（Reduce Motion）。
    3. **Accounts**：多账户管理（`iCloud`、`Feedbin`、`NewsBlur`、`Reader API`、`On My Mac`），含启用开关、添加/删除账户与同步状态。
    4. **Inbox & Mail**：对应现有 `Read Later & Mail`——包含 Inbox 默认保存账户、本地正文提取模式、剪贴板自动填充 URL；IMAP Newsletter 区分「未配置」与「已连接」双状态：未配置时提供完整的 IMAP 邮箱接入表单（服务商预设、服务器/端口、邮箱地址、App Password 密钥链存储、收件人过滤、邮箱标签与连接测试），添加成功后自动在侧栏显示 `Newsletter`，已连接状态下支持同步周期设置、立即同步及一键**移除邮箱**（移除后侧栏自动隐藏 `Newsletter`，且不影响原邮件服务器）。
    5. **Storage**：对应现有 `Storage & Cache` 与 Archive/Trash 生命周期——RSS 未读/已读保留时长、Archive 独立离线存储空间统计、Trash 自动清理天数与立即清空、图片缓存上限与过期天数、本地缓存清理、iCloud 过期数据自动清理。
    6. **Advanced**：允许文章内 JavaScript、开发者 Web Inspector、崩溃日志目录入口。

### 5.5 快捷键体系（Keyboard-First）

| 快捷键 | 功能 | 快捷键 | 功能 |
|---|---|---|---|
| `⌘1` – `⌘6` | 切换 Inbox / Newsletter / Unread / All / Archive / Trash | `M` | 切换已读 / 未读 |
| `↑` / `↓` 或 `J` / `K` | 上一篇 / 下一篇 | `E` | 归档 / 取消归档 |
| `Return` / `→` | 进入三栏阅读模式并聚焦正文 | `⌫`（Delete） | 移至 Trash（在 Trash 中恢复提示） |
| `Esc` / `←` | 退出专注模式 / 返回双栏管理模式 | `⌘N` | 打开 Magic Plus（快速保存链接/订阅） |
| `Space` | 向下翻页；滚到底部后跳至下一篇 | `⌘K` 或 `/` | 呼出 Quick Find 全局快速跳转与搜索 |
| `⌘⇧F` | 切换专注阅读模式（Focus Mode） | `⌘F` | 阅读页内小搜索框（高亮匹配与上下跳转） |
| `⌘,` | 打开 Settings | `U` | 筛选未读条目（含选中项保护与侧栏联动） |

---

## 6. 动效规范（Motion Tokens）

遵循 `Motion.swift` 统一管理，全部动效在系统开启 `accessibilityDisplayShouldReduceMotion` 时自动降级为瞬时切换或极短淡入淡出（`<= 80ms`）。

| 交互场景 | 时长 | 曲线 / 物理模型 | 视觉意图 |
|---|---|---|---|
| Hover 背景 & 按需按钮显隐 | `120 ms`（范围 `100–150 ms`） | `ease-out (0.22, 1, 0.36, 1)` | 轻快不拖沓，含 `55ms` Hover 防抖 |
| 已读 / 未读文字颜色过渡 | `300 ms`（范围 `250–350 ms`） | `ease-out` | 安静退让，杜绝任务勾选感 |
| 文章移除与列表补位（Unread / Trash） | `260 ms`（范围 `200–300 ms`） | `ease-out`（淡出 + 高度收缩） | 保持空间因果关系 |
| 订阅文件夹展开 / 折叠 | `240 ms`（范围 `200–300 ms`） | `ease-out`（高度 + 透明度） | 顺滑树状展开 |
| Magic Plus 按钮旋转与菜单/卡片形变 | `300 ms`（范围 `250–350 ms`） | 轻阻尼 `spring`（`damping ~0.82`） | 源自触发点的空间连续生长 |
| 双栏管理 ↔ 三栏阅读切换 | `360 ms`（范围 `300–450 ms`） | `ease-in-out (0.32, 0.72, 0, 1)` | 连续布局变形而非页面硬切 |
| 进入 / 退出专注模式 | `340 ms`（范围 `300–400 ms`） | `ease-in-out` | 导航淡出，正文自然居中舒展 |

---

## 7. 与 Rillink（NetNewsWire_mod）现有代码的落地映射

| 新设计模块 | 现有代码位置 | 改造策略 |
|---|---|---|
| **Design Tokens & Motion** | [Shared/Motion.swift](file:///Users/yorkson/opt/NetNewsWire_mod/Shared/Motion.swift)（新增 `DesignTokens.swift`） | 统一集中管理 Light/Dark 色值、字体、间距、圆角与 AppKit `CASpringAnimation` 助手 |
| **三模式主窗口与极简 Chrome** | [Mac/MainWindow/MainWindowController.swift](file:///Users/yorkson/opt/NetNewsWire_mod/Mac/MainWindow/MainWindowController.swift) | 重构 `NSSplitViewController` 支持 Management（2 栏）/ Reading（3 栏）/ Focus（1 栏）平滑切换；精简默认 11 按钮 Toolbar；默认移除复古 [MainWindowStatusBarView.swift](file:///Users/yorkson/opt/NetNewsWire_mod/Mac/MainWindow/StatusBar/MainWindowStatusBarView.swift) |
| **六大系统集合** | [Shared/SmartFeeds/SmartFeedsController.swift](file:///Users/yorkson/opt/NetNewsWire_mod/Shared/SmartFeeds/SmartFeedsController.swift) | 由 `Today/Unread/Starred` 演进为 `Inbox / Newsletter / Unread / All Articles / Archive / Trash`，动态监听 Newsletter 配置与 `All Articles` 显隐设置 |
| **Sidebar 视觉重塑** | [Mac/MainWindow/Sidebar/Cell/SidebarCellAppearance.swift](file:///Users/yorkson/opt/NetNewsWire_mod/Mac/MainWindow/Sidebar/Cell/SidebarCellAppearance.swift)、[UnreadCountView.swift](file:///Users/yorkson/opt/NetNewsWire_mod/Mac/MainWindow/Sidebar/UnreadCountView.swift) | 调整图标间距 `4→8pt`，统一无胶囊等宽数字未读计数，赋予 6 个系统集合专属语义色，增加底部轻辅助条 |
| **无圆点文章列表 & 3 种密度** | [Mac/MainWindow/Timeline/Cell/TimelineCellAppearance.swift](file:///Users/yorkson/opt/NetNewsWire_mod/Mac/MainWindow/Timeline/Cell/TimelineCellAppearance.swift)、[TimelineCellLayout.swift](file:///Users/yorkson/opt/NetNewsWire_mod/Mac/MainWindow/Timeline/Cell/TimelineCellLayout.swift)、[TimelineTableRowView.swift](file:///Users/yorkson/opt/NetNewsWire_mod/Mac/MainWindow/Timeline/TimelineTableRowView.swift) | 移除 `UnreadIndicatorView` 圆点与 `starView`；校正标题 `Medium` 与元数据 `Regular` 层级；改为圆角 inset 选中态、无常驻分割线、支持时间分组 Header、3 种密度、Hover 快捷操作与 `NSTableViewRowAction` 滑动 |
| **Magic Plus 与快速导入** | [Shared/ReadLater/SaveReadLaterView.swift](file:///Users/yorkson/opt/NetNewsWire_mod/Shared/ReadLater/SaveReadLaterView.swift)、`AddFeedWindowController.swift` | 整合为右下角 Magic Plus 浮层菜单 + 无模态 Quick Input 卡片（复用 `ReadLaterManager` 与 Feed 自动发现） |
| **正文阅读器 & `Aa` 浮层** | [Mac/MainWindow/Detail/DetailViewController.swift](file:///Users/yorkson/opt/NetNewsWire_mod/Mac/MainWindow/Detail/DetailViewController.swift)、[Themes/Read.nnwtheme/stylesheet.css](file:///Users/yorkson/opt/NetNewsWire_mod/Themes/Read.nnwtheme/stylesheet.css) | 复用并升级 `Read.nnwtheme`，新增顶部 2px 进度条、原地 `Aa` 排版 Popover 与专注模式过渡 |
| **统一数据模型与独立归档存储** | `Modules/Articles/`、`Modules/ArticlesDatabase/`、`Shared/ReadLater/` | 扩展 `sourceType`、`archivedAt`、`archiveState`、`deletedAt`、`readingProgress`；新建 `ArchiveStorage` 隔离离线正文与图片持久化 |
