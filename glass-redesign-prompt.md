# 液态玻璃改版：可复用提示词

把另一个多端 Flutter App 迁移成 NowaSSH 这一版「iOS 27 / Liquid Glass」的样式，
建议不要只说"把界面改好看"，而是给出一份**设计系统迁移说明**：
环境约束 + 设计 token + 组件清单 + 页面规则 + 验收标准 + 反模式。

下面按"直接复制"的形式组织。先替换 `{{...}}` 占位符，再发给编码 Agent。

- 完整版：一次给全，适合上下文足够的 Agent
- 分阶段版：适合长任务，避免一次改太多导致回归
- 短版：快速试水
- 附录：token 速查 + 踩坑清单

---

## 1. 完整版提示词（复制这一段）

```text
# 角色
你是资深 Flutter 客户端架构师 + UI 工程师，熟悉 iOS 27 Liquid Glass 视觉语言、
iPadOS 26/27 顶部标签栏、Flutter GPU / liquid_glass_renderer、Android edge-to-edge
以及 Material 与 Cupertino 混排。你的审美标准是 Apple 系统 App，而不是"渐变+圆角"。

# 任务
把 {{APP_NAME}}（工程路径：{{PROJECT_PATH}}）从现有 UI 迁移到「iOS 27 液态玻璃」体系。
这是设计系统级重构：布局、比例、字号、间距、导航结构、弹层形态一起改；
业务逻辑、数据层、状态管理、路由语义、已有测试保持不变。

# 第一步：审计（先不要改代码）
1) 运行并记录：flutter --version、dart --version、flutter analyze、flutter test。
2) 阅读 lib/ 结构、theme/、路由、5 个主页面、至少 3 个二级页面、pubspec.yaml。
3) 逐页列出问题，至少覆盖：
   - 底部安全区被重复让位（Shell 加一次、页面又写死 110/40）；
   - 固定宽高/Wrap/Row 导致的窄屏溢出；
   - 搜索框/输入框的双层边框（内层 TextField 未清空 fill/border）；
   - 深色页面套浅色 AppBar 造成的浅色横条；
   - 滚动列表每行一张卡、每屏多个 BackdropFilter；
   - 字号 8 种以上混用、圆角/阴影不统一、卡片胖瘦不一。
4) 输出《迁移计划》：文件清单、组件清单、阶段顺序、风险、预计改动范围。
5) 等我确认后再实施；若我明确要求直接做，也先输出计划再动手。

# 环境与依赖（硬性要求）
- Flutter 必须 >= 3.47.0，因为 liquid_glass_renderer 1.0.0-dev.3 的 environment 要求如此。
- 先检查本机 flutter --version：
  * 若 >= 3.47：正常 flutter pub get / build / test。
  * 若显示 3.35.x，但 Dart/引擎是 2026 年的自定义构建：pub get 会因版本号不匹配失败。
    此时保留已解析的 .dart_tool/package_config.json，所有命令加 --no-pub，
    绝对不要为了跑通而降级 liquid_glass_renderer。
- pubspec.yaml 增加：
    liquid_glass_renderer: 1.0.0-dev.3
  若项目已有 vendor 的 xterm/dartssh2 等，保持不动。
- iOS 目标 27.0+：
  * Runner.xcodeproj 中 IPHONEOS_DEPLOYMENT_TARGET = 27.0（所有 target）；
  * ios/Flutter/AppFrameworkInfo.plist MinimumOSVersion = 27.0；
  * ios/Podfile: platform :ios, '27.0'，post_install 把 Pods 的部署目标也设为 27.0；
  * Info.plist 增加 FLTEnableFlutterGPU = true。
- Android：
  * compileSdk = 36、targetSdk = 36、minSdk = 26；
  * 移除 windowOptOutEdgeToEdgeEnforcement，状态栏/导航栏透明、图标深色；
  * manifest 增加 android:enableOnBackInvokedCallback="true"；
  * 补 Android 12+ SplashScreen（windowSplashScreenBackground / AnimatedIcon）；
  * 保持 windowSoftInputMode="adjustResize"。
- 不支持 Flutter GPU 的设备/平台（Web、桌面、低端 Android）必须优雅降级：
  liquid_glass_renderer 会自动走 FakeGlass；性能模式要能整体退回高不透明度玻璃面。

# 设计 token（必须集中到 theme/，页面禁止写死颜色/字号/圆角）
背景：
- bgBase #F4F5FA；页面渐变 #FCFCFE → #EEF2FB → #F9F1F6（top→bottom）；
- 三团柔光：蓝 #7FA6F0 18%、紫 #B58AE8 15%、粉 #F5A8C0 12%，径向渐变到透明。
玻璃：
- 卡片白 72%（先与 bgBase 压平成不透明色再画，原因见"关键经验"）；
- 卡片渐变 top ≈ #FCFDFF，bottom ≈ #F7F9FD；
- 描边白 90% / 0.8px，卡片阴影 #0B1020 8%（y+8、blur 28）+ 4%（y+1、blur 3）。
文字：
- Primary #0B0B0F，Secondary #5C5C66，Muted #8E8E96，Separator rgba(60,60,67,0.12)。
强调色（可按品牌替换，但保持一个主色 + 一个渐变末色）：
- accent #6553E0，gradient #7B68EE → #A78BFA，tint rgba(101,83,224,0.12)。
状态色（文字必须有对比，不要只靠颜色）：
- good #248A52，warn #B26A00，serious #C2571F，critical #D70015。
圆角：
- 卡片 24，Sheet 34，输入框 12，Chip/按钮胶囊（999 / StadiumBorder）。
间距：
- 页面 gutter 20，4/8/12/16/24；触控最小 44。
字号/行高（中文用系统字体，英文数字用默认 SF/Roboto，字距 -0.2 ~ -0.6）：
- largeTitle 34/1.16 w700；title1 28/1.2；title2 22/1.24；title3 20/1.26；
- headline 17/1.29 w600；bodyLarge 17/1.35；body 15/1.4；secondary 14；
- label 13；caption 12；caption2 11；mono 13 / monoSecondary 12。
- 限制系统字号最大 1.2 倍，最小 0.9，防止仪表盘/表格被撑破。

# 导航与浮层几何（iOS 27 实测值，直接照抄）
底部 Tab Bar：
- 高 62，左右 20，圆角 31，底部距离 = max(安全区 - 13.5, 20)；
- 选中项是 46×30 胶囊（accent tint）+ 图标 22 + 文字 10pt；
- 点按带 selection haptic + 120ms 按压缩放；
- 每屏只创建一个 LiquidGlassLayer（这是一次背景捕获）。
宽屏（>=700）：
- 切换为顶部玻璃胶囊（高 62，最大宽 620，距顶部安全区 8）；
- 页面内容 topInset = 安全区 + 62 + 8；
- 页面内容最大宽度 960 居中，禁止把卡片拉成 2500px 宽。
二级页导航栏：
- 44pt 工具条 + 状态栏；实时模糊 18 + 白色 72%；
- 标题 17pt w600 居中；返回键只用 chevron；操作图标 22；
- Scaffold 必须 extendBodyBehindAppBar，背景铺到导航栏后面（否则黑带）。
Sheet：
- 四边内缩 10，圆角 34，拖拽条 36×5，标题 22；
- 底部弹层用统一入口，不要各页面自己 showModalBottomSheet。
列表：
- inset grouped：一张玻璃卡多行 + 0.5pt 发丝分隔线，行高 44–64；
- 行内图标放 30×30 圆角底座（tinted 12%），chevron 20；
- 长列表（文件/进程/服务）用"一层玻璃背景 + 懒加载 ListView"。

# 组件层（先建，再改页面）
至少落地这些组件，命名可调整但职责一致：
- GlassContainer：玻璃面基座，支持 flat / blurred 两级；
- GlassCard：单块内容卡，按压缩放 0.985，禁止水波纹；
- GlassGroup：一张卡多行 + 自动分隔线；
- GlassListView：懒加载长列表 + 单层玻璃背景；
- GlassRow：图标、标题/副标题、chevron、trailing、footer；
- GlassChip / GlassSegmentedControl：胶囊筛选与 iOS 分段控件；
- GlassButton / GlassIconButton / GlassFab：主/次/幽灵/危险 + 44pt 图标按钮；
- GlassPageTitle：34pt 大标题 + 副标题，不占固定高度；
- GlassAppBar：44pt 玻璃导航栏（dark 变体给终端/深色页）；
- GlassNavBar / GlassTopTabBar：手机底部胶囊 / 宽屏顶部胶囊；
- GlassSheet / GlassActionSheet：iOS 浮层与动作表；
- StatusDot、EmptyState、ErrorPanel、SectionHeader。
页面里不允许再出现裸 `Card`、`AppBar`、`SegmentedButton`、`PopupMenuButton`，
统一替换为以上组件。

# 页面迁移规则
1) 先做 Shell：背景只画一次，页面全部透明 Scaffold；
2) 用 InheritedWidget（如 GlassShellScope）把底部/顶部让位传给页面，只让一次；
   页面最后放 28pt 的 GlassBottomSpacer，不要写 110/40；
3) FAB 由 PageScaffold 统一放到 Tab Bar 之上；
4) 主页面：大标题 → 搜索/筛选 → 一张分组卡列表；
5) 设置类页面：分组标题 + 一张卡多行 + 行内 Switch/数值/chevron；
6) 详情类页面：身份卡 + 4 列操作宫格 + 内容卡；
7) 深色页面（终端/日志）：深色玻璃 AppBar + 键栏贴键盘上沿，键栏单行横向滚动；
8) 宽屏：内容最大 960 居中，Tab Bar 换顶部胶囊；
9) 每改完一个页面，立刻截图 + flutter analyze，不要攒到最后。

# 性能与降级（硬性）
- 滚动列表卡片一律 flat，不用 BackdropFilter；
- 每屏最多一个独立 LiquidGlassLayer（导航 / Sheet / Tab Bar 三者择一为主）；
- 背景用 RepaintBoundary 包住，滚动不重绘背景；
- 性能模式关闭玻璃时，用高不透明度玻璃面回退，层级不变；
- 长列表禁止 Column 全量构建，必须 ListView.builder / SliverList。

# 关键经验（务必写进实现，避免返工）
1) Impeller OpenGLES 上"半透明白色作为独立 gradient layer"会偏灰：
   卡片先把白色压平到背景基色再画（Color.alphaBlend），保证颜色稳定；
   真正的折射/模糊只留给导航、Sheet、Tab Bar。
2) withValues(alpha:) 是"替换 alpha"，不是乘算；阴影想用 4% 就写 0.04，
   不要写 shadowColor.withValues(alpha: 0.5)。
3) 搜索框内层 TextField 必须 filled:false + border/enabledBorder/focusedBorder none，
   否则胶囊里会再出现一个输入框边框。
4) 二级页必须 extendBodyBehindAppBar + 内容 top padding = AppBar 高 + 状态栏，
   否则玻璃 AppBar 背后是透明窗口，会渲染成黑带。
5) 终端/Flutter 视图不要在 initState 里通过回调触发父级 setState，
   改为 addPostFrameCallback 后再连接。
6) 底部 Tab Bar 的让位只能有一处；页面再写死 padding 就会出现"底部一大片空白"。
7) 窄屏/长文本必须 Expanded/Flexible/ellipsis；不要用固定 168pt 文本 + 进度条横排。
8) 页面级字号统一走 GlassText，禁止再出现 8 种裸 fontSize。
9) 所有状态色必须配文字/图标，不能只靠红绿。
10) 改 UI 不改变业务：保留现有 provider/service/repository、路由参数、埋点、
    权限与错误处理；每阶段结束跑原有测试。

# 验收标准（缺一不可）
- flutter analyze 0 issues；
- flutter test 全绿（含原有测试）；
- flutter build apk --debug --no-pub 成功；iOS 具备 macOS 时 pod install + build 成功；
- 逻辑宽度 320 / 360 / 393 / 430，字号 1.2 倍下无 overflow；
- 5 个主页面 + 3 个二级页面截图（手机 + 平板/横屏）；
- 底部内容不被 Tab Bar 遮挡，FAB 在 Tab Bar 之上；
- 滚动列表无实时模糊；每屏只有一个液态玻璃层；
- iOS 27 部署目标、Android targetSdk 36 + edge-to-edge 生效；
- 性能模式关闭后仍然可读、层级正确；
- 提供改动文件清单、前后截图、已知限制。

# 输出方式
- 第一阶段只输出审计 + 计划；
- 实施阶段每次只改一个层次（token → 组件 → Shell → 单页 → 其余页面 → 平台配置），
  每阶段给出：改动文件、截图、analyze/test 结果；
- 最后给一份迁移说明（设计 token、组件 API、页面结构、遗留问题）。
```

---

## 2. 分阶段提示词（长任务推荐）

一次把所有页面丢给 Agent，最容易出现"只改了颜色、布局还是乱的"。
建议拆成 5 轮：

### 第 1 轮：审计 + 计划

```text
只做审计，不改代码。阅读 {{PROJECT_PATH}} 的 lib/、theme、路由、主页面与二级页。
运行 flutter --version / dart --version / flutter analyze / flutter test。
输出：
1) 当前 UI 问题清单（按页面）；
2) 目标设计 token（颜色/字号/圆角/间距/导航几何）；
3) 要新建的组件清单；
4) 迁移顺序与风险；
5) 需要我确认的 3 个问题。
```

### 第 2 轮：Token + 主题 + 基础组件

```text
只做设计系统层，不改业务页面：
1) 新建/重写 glass_tokens.dart、glass_text_styles.dart、glass_theme.dart；
2) 实现 GlassContainer / GlassCard / GlassButton / GlassChip /
   GlassSegmentedControl / GlassRow / GlassGroup / GlassListView；
3) 写一个临时 Demo 页面，把这几个组件在 393×852 和 1024×1366 下排一遍；
4) 截图 + flutter analyze。
要求：颜色/字号/圆角全部来自 token；卡片扁平、不写死 padding。
```

### 第 3 轮：Shell + 导航 + Sheet + 一个样板页

```text
只做 App 壳和一个样板页（概览/首页）：
1) AppShell：背景、GlassShellScope、底部 iOS 27 胶囊 Tab Bar；
2) 宽屏切换顶部胶囊；
3) GlassAppBar、GlassSheet、GlassActionSheet；
4) PageScaffold 统一处理底部让位、FAB、宽屏 maxWidth 960；
5) 概览页按"大标题 → 聚合卡 → 列表卡"改造。
给出 393 与 1024 宽度截图；确保底部没有双倍留白。
```

### 第 4 轮：其余页面（每轮 1–2 页）

```text
按计划继续迁移 {{页面 A}}、{{页面 B}}：
- 使用已建组件，不再新增临时样式；
- 搜索框/输入框用统一组件；
- 列表用 GlassGroup 或 GlassListView；
- 每页改完立刻截图 + analyze；
- 不改变业务逻辑与路由。
```

### 第 5 轮：平台配置 + 验收

```text
1) iOS 27 部署目标 / Podfile / AppFrameworkInfo / FLTEnableFlutterGPU；
2) Android targetSdk 36 / minSdk 26 / edge-to-edge / SplashScreen；
3) 320/360/393/430 宽度 + 1.2 字号检查；
4) 性能模式检查；
5) 输出验收报告与已知限制。
```

---

## 3. 短版提示词（快速试水）

```text
把 {{APP}} 的 UI 迁移到 iOS 27 液态玻璃风格（参考 NowaSSH 1.1）：
- Flutter >= 3.47 + liquid_glass_renderer 1.0.0-dev.3；SDK 版本不匹配时用 --no-pub，别降级依赖。
- 先建 token/组件：20pt gutter、24/34 圆角、34pt 大标题、17pt 行标题、44pt 触控；
  卡片白玻璃（与背景压平）、0.5pt 分隔线、iOS 分组列表。
- Shell 用 iOS 27 胶囊 Tab Bar（高 62、左右 20、底部 max(安全区-13.5,20)）；
  宽屏顶部胶囊 + 内容 maxWidth 960。
- 滚动卡片不做 blur；每屏最多一个 LiquidGlassLayer；性能模式可回退。
- 二级页玻璃 AppBar + extendBodyBehindAppBar；Sheet 四边内缩 10、圆角 34。
- 底部让位只做一次；FAB 放 Tab Bar 之上；修掉双边框/固定宽度/深色页黑条。
- 业务逻辑与测试不变；验收：analyze 0 issues、tests 全绿、手机+平板截图、无 overflow。
先给审计和计划，再按 token → 组件 → Shell → 页面 顺序实施。
```

---

## 4. 附录

### 4.1 变量替换表

| 占位符 | 填什么 |
| --- | --- |
| `{{APP_NAME}}` | 目标 App 名称 |
| `{{PROJECT_PATH}}` | 工程绝对路径或 workspace 相对路径 |
| `{{BRAND_ACCENT}}` | 品牌主色（默认用 #6553E0） |
| `{{PAGES}}` | 主页面/二级页清单 |
| `{{PLATFORMS}}` | iOS / Android / Web / Desktop（多端时写清降级要求） |

### 4.2 组件清单速查

```
GlassContainer / GlassCard / GlassGroup / GlassListView / GlassRow
GlassChip / GlassSegmentedControl
GlassButton / GlassIconButton / GlassFab
GlassPageTitle / GlassAppBar / GlassNavBar / GlassTopTabBar
GlassSheet / GlassActionSheet
StatusDot / EmptyState / ErrorPanel / SectionHeader
PageScaffold + GlassShellScope
```

### 4.3 最容易返工的 6 件事

1. 底部留白双算（Shell + 页面各一次）——用 InheritedWidget 统一。
2. 每张卡都上 BackdropFilter——滚动列表必须 flat。
3. 半透明白在 Impeller GLES 上发灰——先压平再画。
4. 玻璃 AppBar 背后透明——`extendBodyBehindAppBar` + 背景铺满。
5. 搜索框/输入框双层边框——内层 TextField 清空 fill/border。
6. 宽屏卡片拉满——内容 maxWidth 960 居中。

### 4.4 验证命令

```bash
flutter --version
dart --version
flutter analyze
flutter test --no-pub
flutter build apk --debug --no-pub
# iOS（macOS）：
cd ios && pod install
flutter build ios --no-pub
# 模拟器截图（Android）：
adb shell screencap -p /sdcard/shot.png
adb pull /sdcard/shot.png ./shot.png
```
