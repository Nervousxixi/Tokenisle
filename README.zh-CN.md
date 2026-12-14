<p align="center">
  <img src="docs/assets/hero.svg" alt="Tokenisle：住在 Mac 刘海里的学习计时器与 AI 用量监控" width="100%">
</p>

<p align="center">
  <a href="https://nervousxixi.github.io/Tokenisle/"><b>官网</b></a> ·
  <a href="#下载"><b>下载</b></a> ·
  <a href="#构建与运行"><b>构建</b></a> ·
  <a href="#隐私说明"><b>隐私</b></a> ·
  <a href="README.md">English</a> | 简体中文 | <a href="README.zh-TW.md">繁體中文</a>
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white">
  <img alt="Swift 5.10" src="https://img.shields.io/badge/Swift-5.10-F05138?logo=swift&logoColor=white">
  <img alt="零依赖" src="https://img.shields.io/badge/dependencies-0-4fd1ff">
  <img alt="零遥测" src="https://img.shields.io/badge/telemetry-none-8b5cf6">
  <a href="LICENSE"><img alt="MIT 许可" src="https://img.shields.io/badge/license-MIT-lightgrey"></a>
</p>

<p align="center">
  <img src="docs/assets/demo.gif" alt="专注岛从小胶囊展开成专注卡片，再收回去" width="600">
</p>

**Tokenisle** 是一款原生 macOS 应用，把学习计时器（番茄钟 + 正计时）和 AI 用量监控放进刘海区域的专注岛、菜单栏和屏幕边缘浮窗。纯 Swift，零第三方依赖，零遥测。

> **免责声明**：Tokenisle 是独立项目，与 Apple、Anthropic、Google、OpenAI、Muse、xAI、Cursor 均无关联或背书。AI 用量监控会读取其他应用已保存在你 Mac 上的凭据，并调用非公开文档的接口，随时可能变化或失效。开启前请自行确认符合各服务条款。

## 亮点

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/assets/timer-zh.png" alt="专注圆环：45 分钟的一段还剩 26:00">
      <h3>转一下圆环，开始专注。</h3>
      番茄钟或正计时，直接拖动圆环设定时长。圆环下方有快捷时长，也能像「时钟」App 一样滚动选择 1 秒到 5 小时的任意时长，每段专注都能打标签。
    </td>
    <td width="50%" valign="top">
      <img src="docs/assets/usage-zh.png" alt="Claude、Antigravity、Gemini、ChatGPT、Muse 的用量卡片">
      <h3>额度用完之前，先看见。</h3>
      Claude、Antigravity、Gemini、ChatGPT、Muse 的 5 小时与每周额度并排显示。快用完时卡片先变橙、再变红。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <p align="center"><img src="docs/assets/dock.png" alt="屏幕边缘面板" height="300">&nbsp;&nbsp;<img src="docs/assets/detail-zh.png" alt="Claude 详情卡片" width="260"></p>
      <h3>不碍事，随手可及。</h3>
      停靠在屏幕左边或右边的玻璃面板，平时收成一条细线，鼠标靠近就滑出来；移到圆环上就能看到详细数字。
    </td>
    <td width="50%" valign="top">
      <img src="docs/assets/ledger-zh.jpg" alt="Token 账本：总量、费用、实时速度与活动热力图">
      <h3>每一个 token，都有记录。</h3>
      Token 账本读取本机 Claude Code、Codex、Antigravity 的会话记录（只读模型名称和 token 数，从不读对话内容），显示总量、等值 API 费用、实时速度和全年活动。
    </td>
  </tr>
</table>

收起时的专注岛和系统的音乐岛一样：摄像头外面一颗纯黑胶囊，专注进度以一圈细线描在胶囊外侧。

## 功能

功能模块（学习计时、AI 用量）与桌面入口（专注岛、菜单栏、边缘浮窗）可自由组合，各至少保留一项。

### 专注岛 / 刘海
- 支持 OLED 挖孔屏（悬浮药丸）与经典刘海屏（贴顶轮廓），自动识别，也可在「设置 › 专注岛」手动指定。
- 与系统灵动岛共存：空闲时占中间；有音乐或摄像头/麦克风活动时让位为系统岛旁 33pt 圆形副岛；音乐与摄像头/麦克风同时活跃时移到左侧小胶囊。共 5 种位置模式（含「始终占领居中主岛」）。暂停播放后等待（仍有曲目时 12s、播放器空闲后 0.8s）再回中间。
- 单击打开快捷小卡（也可在「设置 › 专注岛」开启单击直接展开全部信息）；点标题行或 ⌄ 打开完整面板。右键或按住 0.5s 打开菜单；Option+单击快速开始/暂停。Esc、双指上滑或点击外部收起卡片。可选悬停展开。
- 无摄像头挖孔的外接显示器或 Mac 自动切换为 24pt 贴顶紧凑迷你胶囊。
- 番茄钟阶段结束时从专注岛落下完成卡片（开始下一段 / 稍后 / 打开面板），20s 后自动收起（悬停时不收），不重复发系统通知。

### 菜单栏与边缘浮窗
- 菜单栏图标：左键打开面板；右键菜单含 **打开主面板**、**刷新全部 AI 配额**、**专注岛位置模式**、**设置...**、**退出 Tokenisle**（关闭的模块对应项会隐藏）。
- 屏幕边缘磁吸浮窗：拖动顶栏到屏幕左/右边缘（含四个角落）24pt 内即可吸附成 3pt 细条，悬停滑出（可选空闲时完全隐身）；可固定展开或在任意位置悬浮；会记住停靠的显示器。

### 学习计时与历史
- 番茄钟（默认 25 / 5 / 15 分钟，每天第 4 段的倍数进入长休息）与带周期环的正计时（5–240 分钟，默认 60）。
- 圆环下方的快捷时长默认 25 / 45 / 60 / 100 分钟（可拖动排序，最多五个）；专注时长可设 1 秒到 5 小时，直接输入或用时、分、秒滚轮选择（可滚动也可拖动）；短休 1–60、长休 1–90 分钟。
- 基于单调时钟计时，修改系统时间不会让计时冻结或跳变。
- 学习标签（5 个默认、8 种可选颜色，可新增、改名与删除）与历史窗口（今日 / 近 7 天 / 全部），含按标签占比、单条删除与清空。

### AI 用量监控
| 平台 | 数据来源 |
|---|---|
| Claude | 读取 Claude Code 存在登录钥匙串里的令牌，请求 Anthropic 用量接口（5h / 7d）。可选备用来源：在应用内登录一次 claude.ai，Anthropic 接口被限流或令牌过期时，改从 claude.ai 读取同样的数字。 |
| Antigravity | 运行本机 `agy usage --json`；失败时查询本机运行中的 Antigravity 语言服务（`127.0.0.1`）。 |
| Gemini | 在应用内登录一次后，用隐藏网页视图加载 gemini.google.com/usage。 |
| ChatGPT | 只读 Codex CLI / ChatGPT 应用保存在 `~/.codex/auth.json` 的令牌（从不写入），请求 chatgpt.com 的用量接口（5h / 7d）。 |
| Muse | 在应用内登录一次后，用隐藏网页视图加载 muse.ai，读取页面上的「已用 %」。 |
| Grok Bot *（仅可选构建开关）* | 通过浏览器（PKCE）在 cursor.com 授权；令牌存于登录钥匙串。 |

- Grok Bot 放在可选构建开关（optional build flag）`TOKENISLE_GROKBOT` 后面，**默认不包含**。默认构建监控五个平台（Claude、Antigravity、Gemini、ChatGPT、Muse），不含任何 Grok Bot 代码；用 `TOKENISLE_GROKBOT=1` 构建会多出 Grok Bot 作为第六个平台（见下文「可选构建开关：Grok Bot」）。
- 与计时器同开时为 2×2 卡片；只开 AI 用量时一平台一行；可拖动排序。
- 自动刷新 1 / 3 / 5 / 10 分钟（默认 3）。出错时「重试」只重新拉取，只有未登录才打开登录流程。

### Token 账本
- 「设置 › Token 账本」统计本机 Claude Code、Codex、Antigravity 会话记录里的 token：今天、本周、本月或全部，附等值 API 费用（单价可改）、缓存命中率、实时每秒 token 数，以及每日活动的 2D 热力图或 3D 天际线。
- 只读取并保存模型名称、时间、ID 与 token 数，从不读取消息内容；只有打开这一页时才会扫描记录。

### 其他
- Carbon 全局快捷键（无需辅助功能权限）：⌃⌥P 开始/暂停，⌃⌥L 打开/收起专注岛；可重新录制，冲突会在「设置 › 通用与语言」里提示。
- 中文 / English（或跟随系统），即时切换。
- 浅色 / 深色 / 跟随系统，可调主强调色、光晕 / 进度微光、玻璃底色、玻璃不透明度（35–95%）与光晕强度（0–100%）。
- 数据文件原子写入；无法读取的文件会改名为 `<文件名>.corrupt-<时间戳>` 保留，不会被覆盖。

## 系统要求

- macOS 14 (Sonoma) 及以上
- 构建：Swift 5.10+（Xcode 15.3+ 或 Command Line Tools）

## 下载

1. 在 [Releases](https://github.com/nervousxixi/Tokenisle/releases/latest) 下载 `Tokenisle-<版本>-macOS.zip`（或始终指向最新版的 [Tokenisle-macOS.zip](https://github.com/nervousxixi/Tokenisle/releases/latest/download/Tokenisle-macOS.zip)），解压后把 **Tokenisle.app** 拖进「应用程序」。
2. 这个 App 没有经过 Apple 公证（只有临时签名），第一次打开时 macOS 会说无法检查它是否含有恶意软件，点「完成」。
3. 打开「系统设置 › 隐私与安全性」，滚到「安全性」，在「已阻止使用 Tokenisle」旁点「仍要打开」，输入密码确认。之后就能正常打开。
   - macOS 14 也可以在访达里按住 Control 点 App，选「打开」，再点「打开」。
   - 或者在终端执行：`xattr -dr com.apple.quarantine /Applications/Tokenisle.app`
4. Tokenisle 在菜单栏和刘海里，不在程序坞（见「首次启动与权限」）。

下载版是默认构建（五个平台，不含 Grok Bot）。想自己编译，请看下面。

## 构建与运行

```bash
git clone https://github.com/nervousxixi/Tokenisle.git && cd Tokenisle
swift run TokenisleTestRunner   # 可选；运行自测（其中一项会写入并删除一个临时登录钥匙串条目）
bash scripts/build_app.sh        # 生成 build/Tokenisle.app（ad-hoc 签名）
open build/Tokenisle.app
```

- 下载 ZIP 而不是 clone？`cd` 进解压出来的文件夹即可（例如 `Tokenisle-main`），文件夹名不影响构建。
- 构建不需要联网（没有第三方依赖包）。在 Apple 芯片的 Mac 上从零构建约需 1 分钟（测试约 30 秒、Release 构建约 50 秒），之后为增量构建。
- 重新构建前请先退出正在运行的 Tokenisle（`build_app.sh` 会替换 `build/Tokenisle.app`）。
- **首次打开与 Gatekeeper**：在本机从源码构建的包通常可直接打开。如果打开下载或带隔离属性的 `.app` 被 macOS 拦截，可右键应用 → **打开**（或在 **系统设置 › 隐私与安全性** 点击 **仍要打开**），或仅对你信任的构建运行 `xattr -dr com.apple.quarantine /path/to/Tokenisle.app`。
- 完整构建说明、Gatekeeper 处理、改版本号与开发者开关详见 [docs/BUILDING.md](docs/BUILDING.md)（英文）。

## 首次启动与权限

- **无 Dock 图标**：Tokenisle 是菜单栏应用（`LSUIElement = true`），不会出现在程序坞（Dock）或 `⌘Tab` 中。首次启动会弹出 3 页 **新手引导**，用于选择功能模块（默认选中 **学习计时 + AI 用量**）与桌面入口；之后随时可在 **设置 › 通用与语言** 重看。
- **找不到专注岛时去哪里**：请查看内置屏幕顶部居中与屏幕右上角菜单栏中的 **Tokenisle** 图标。如果开启了空闲时隐藏、暂时关闭了专注岛，或在无挖孔/外接显示器上未看到，可点击右上角菜单栏图标、按默认快捷键 `⌃⌥L`（若已启用），或进入 **设置 › 通用与语言** 检查已启用的 **桌面入口**。
- **通知**（可选）：仅在第一次真正需要发送通知横幅时才请求权限。
- **钥匙串**（仅 AI 用量模块）：通过 `/usr/bin/security` 访问；读取 Claude Code 的条目前 macOS 可能弹一次确认。
- **辅助功能 / 摄像头 / 麦克风权限**：均不需要（仅读取设备是否占用的布尔元数据，不采集音频或视频）。
- **屏幕录制权限**（可选，默认关闭）：仅当你在 **设置 › 专注岛** 手动开启「增强实时活动避让」时才会请求，且只读取系统 `MenuBarAgent` 顶部居中 `360×44pt` 区域的透明通道来识别 iPhone 通话等实时活动，不采集任何其他窗口或屏幕内容。
- **开机自动启动**：默认关闭（**设置 › 通用与语言**）。如需开启，建议先将 `Tokenisle.app` 移入 `/Applications`——直接放在 `build/` 目录可能被 macOS 拒绝注册为登录项。

## 隐私说明

Tokenisle **没有任何遥测、统计或自建服务器**。学习记录和设置只留在你的 Mac 上。

**写入的文件** —— `~/Library/Application Support/Tokenisle/`（或 `$TOKENISLE_DATA_DIR`）。从 FocusIsland 1.0 升级时，第一次启动会把 `~/Library/Application Support/FocusIsland/`、设置和 Grok Bot 登录复制过来一次，旧的不删：
`timer_state.json`（计时设置、标签、学习记录）、`theme_config.json`（外观）、`surface_settings.json`（模块、入口、快捷键、语言、专注岛选项）、`hud_state.json`（浮窗位置、显示器）、`token_ledger.json` / `token_ledger_cache.json`（Token 账本的单价与订阅费 / 各日志文件的 token 计数），以及文件损坏时的 `*.corrupt-*` 备份。连接 Antigravity 时会在系统临时目录（`$TMPDIR`）写一个一次性的 `focusisland_agy_login.command` 并用终端打开。

**读取的文件** —— 上述文件；`/Applications` 与 `~/Applications` 中的应用图标；`agy` 可执行文件位置；`~/.codex/auth.json`（ChatGPT，只读）；以及仅在「设置 › Token 账本」打开时读取的本机 Claude Code / Codex / Antigravity 会话日志（`~/.claude/projects`、`~/.codex/sessions`、`~/.codex/archived_sessions`、`~/.gemini/antigravity/brain`），只保留模型名、时间、ID 与 token 数。

**钥匙串条目**（经 `/usr/bin/security`）：
- `Claude Code-credentials` —— 只读。
- `io.github.nervousxixi.Tokenisle.grokbot` / `oauth_tokens` —— Grok Bot 令牌：登录时写入、刷新时读取、断开时删除（仅在启用并连接 Grok Bot 后使用）。

**网络** —— 仅在 AI 用量模块开启时，且只直连各服务：
`api.anthropic.com`（Claude）、`claude.ai`（Claude 备用来源，仅在你连接后使用，网页视图的登录态存于系统 WebKit 存储）、`gemini.google.com` 与 `accounts.google.com`（Gemini，网页视图的登录态存于系统 WebKit 存储）、`chatgpt.com`（ChatGPT，令牌读自 `~/.codex/auth.json`）、`muse.ai`（Muse，网页视图的登录态存于系统 WebKit 存储）、`cursor.com` / `api2.cursor.sh`（Grok Bot，仅在启用并登录后请求）、`127.0.0.1`（本机 Antigravity 服务），以及 `agy` CLI 自身的请求。用量结果只保存在内存中。

**启动的进程** —— `/usr/bin/security`（钥匙串）、`agy`、`/bin/ps`、`/usr/sbin/lsof`（Antigravity，仅 AI 用量开启时），以及一个报告系统 Now Playing 状态的 `/usr/bin/osascript` 辅助进程（随应用运行、随应用退出）。

**每秒观察的元数据** —— 屏幕上的窗口列表（所属应用、名称、位置，不含窗口内容），以及音频输出、麦克风（音频输入）与摄像头是否在用（仅读取布尔状态，不录制音频或视频）。仅用于摆放专注岛（选择固定位置模式时停止该轮询）。此外，还会监听全局鼠标移动与点击坐标，仅用于专注岛悬停展开和点击外部收起卡片（不监听键盘输入，仅通过 Carbon 注册两个可自定义全局快捷键）。

关闭 AI 用量模块即停止全部轮询、钥匙串读取与网络请求。注意：全新安装时该模块默认开启，所以启动时就会进行第一次查询。

## 已知限制

- 专注岛尺寸与偏移基于一台 14" OLED 挖孔 MacBook Pro 校准，其他屏幕可能略有偏差；无挖孔屏幕在顶部居中显示悬浮药丸。
- Now Playing 检测依赖 Apple 私有 MediaRemote 框架（经 `osascript`），未来 macOS 版本可能失效。
- 所有六个 AI 平台都依赖非公开接口或网页结构，随时可能失效或限流（如 HTTP 429）。
- 下载版只有临时签名、没有公证，第一次打开需要在系统设置里允许（见「下载」）。

## 参与贡献

见 [CONTRIBUTING.md](CONTRIBUTING.md)（英文）。代码结构（模块划分、数据流、专注岛窗口、持久化、测试）见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)（英文）。

## License

[MIT](LICENSE) © 2026 Nervousxixi。

---

另见：[CHANGELOG.md](CHANGELOG.md)（版本历史，英文）· [SECURITY.md](SECURITY.md)（漏洞报告，英文）· [CONTRIBUTING.md](CONTRIBUTING.md)（参与贡献，英文）
