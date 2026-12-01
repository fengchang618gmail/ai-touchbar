# ai-touchbar

**把 AI 状态、剩余额度、今日 token、模型与思考等级放到 Touch Bar，抬手处理审批。**

一个原生 macOS 菜单栏 App。无需 API Key，无需 Python、Homebrew 或 Xcode。支持 Intel 和 Apple Silicon；没有 Touch Bar 的 Mac 同样可以通过菜单栏使用。

[下载最新版安装包](https://github.com/fengchang618gmail/ai-touchbar/releases/latest) · [English quick start](#english-quick-start) · [反馈问题](https://github.com/fengchang618gmail/ai-touchbar/issues)

## 界面预览

![v1.0.6 原生卡片预览：状态、今日 M 用量、5h / 7d 剩余、模型与 High 等级](docs/images/status-v1.0.6.png)

左上是工作状态，右上是今日累计用量，左下是余量，右下是最近上报的模型与思考等级。GPT 两档余量使用 **`5h…% / 7d…%`** 分隔；Claude 查不到订阅额度时显示 **「余量未知」**。

**预览基于 v1.0.6 生产版卡片和原生审批控件，不是实体 Touch Bar 截屏。** 首图沿用本机显示字段快照，Claude 模型使用展示示例 `Sonnet 5 High`；下方审批和滚动图也使用示例数据。截图中的用量、额度及模型会随会话变化，不是固定值。[查看图片来源与生成方法](docs/images/README.md)

项目现名 **ai-touchbar**。1.0.6 恢复早期截图中的角色样式，保留现有余量、今日用量、模型与审批布局。

## 三步安装

1. 在 [Releases](https://github.com/fengchang618gmail/ai-touchbar/releases/latest) 下载 `ai-touchbar-1.0.6-universal.dmg` 并打开。
2. 把 **ai-touchbar** 拖入 **Applications（应用程序）**。
3. 从 Applications 双击打开。App 会自动配置本用户的审批 Hooks，并默认开启登录自启动。

当前公开版本采用 ad-hoc 签名，**尚未经过 Apple 开发者签名和公证**。第一次打开若被系统拦截，请先尝试打开 App，再到 **系统设置 → 隐私与安全性 → 仍要打开** 确认。无需关闭 Gatekeeper 或执行终端命令。[Apple 官方说明](https://support.apple.com/102445)

从旧版 Codex Touch Bar 升级时，先退出旧版，再安装并打开 `ai-touchbar.app`。应用会替换本项目旧名称的 Hooks，并保留原有登录自启动开关；确认新版正常后可移除旧 App。由于 Hook 路径改变，Codex 需要重新审查并信任，Claude Code 需要新建会话。

首次配置后，还需要完成客户端自身的信任步骤：

- **Codex / ChatGPT**：在 ChatGPT **设置 → Hooks** 审查并信任「等待 Touch Bar 审批」；终端 Codex 可使用 `/hooks`。
- **Claude Code / Desktop 本地 Code**：重启或新建会话，使用户 Hooks 生效。
- 如系统要求允许登录项目，在 **系统设置 → 通用 → 登录项** 中允许。之后每次登录自动启动；菜单栏可随时关闭。

最低系统为 **macOS 13 Ventura**。Touch Bar 显示需要带实体 Touch Bar 的 MacBook Pro；MacBook Air、没有 Touch Bar 的 MacBook Pro 和桌面 Mac 使用菜单栏及审批窗口。安装包包含两种 CPU 架构，不要求 Rosetta。未经实机验证的旧系统和 Intel 设备仍可能存在兼容问题，欢迎反馈。

## 能做什么

| 功能 | GPT / Codex | Claude |
| --- | --- | --- |
| 工作、待命、完成、停止状态 | 本机 Codex 会话日志 | Code Hooks + Desktop Cowork 生命周期 |
| 额度余量 | 5h / 7d 两个位置始终保留；窗口重置等待上报时显示待刷新 | 读取不到时显示「余量未知」，不推断为无限 |
| 模型名称 | 当前会话日志上报的模型；支持简化与横向滚动 | 最近可读取的响应模型；菜单与详情注明客户端来源 |
| 思考等级 | 上报的 High / H 等等级 | 读取本轮覆盖值、响应等级与会话 effort；缺失时明确标注未知 |
| 今日用量（M） | 本地 00:00 起的 Codex 会话与归档增量 | 本地 00:00 起的 Code / 子会话与 Desktop Code / Cowork 已上报用量 |
| 用量参考（仅详情） | 本地会话累计已用 token | 最近本地 Claude Code 会话，含输入、输出和缓存 token |
| 额度重置 | 日志最近上报、尚未过期的重置时间 | 暂不支持订阅额度 |
| 同意 / 拒绝审批 | 客户端发出的 `PermissionRequest` Hooks | Claude Code / Desktop 本地 Code 的 `PermissionRequest` Hooks |
| 没有 Touch Bar | 菜单栏查看与审批窗口 | 菜单栏查看与审批窗口 |

详情中的 Claude 会话参考 token 来自本机 `~/.claude/projects/` 日志，按消息 ID 去重，不代表 Cowork 或全账户用量。首次读取超过 8 MB 的单个会话时只统计尾部并标注「片段」；之后增量更新，避免反复扫描整份日志。尚无日志时显示暂无记录，不估算额度。

GPT 卡片和菜单栏的百分比是**剩余**额度，按 `100 − 客户端上报的已用百分比` 计算。例如已用 61% 时，5h 窗口显示 `5h39%`；两档合起来如 `剩余 5h39% / 7d42%`。客户端没有提供账户剩余 token 的绝对数量，因此不估算剩余多少枚 token。5h / 7d 中间使用 ` / `（空格、斜杠、空格）分隔。两个位置始终保留：没有记录时显示 `—`，记录过期时显示「待刷新」，收到新报告后恢复百分比。不会把待刷新推断为 100%，也不会用累计已用 token 代替。

详情中的 token 仅作为已用量参考：它是日志中的本地会话累计用量，包含重复上下文和缓存等客户端计数，不代表账单金额或本次回答字数。最新活跃会话优先，最多检查近期 8 条索引记录和今天 / 昨天的最近 4 个日志；不是全账户或所有历史聊天的汇总。

## 当前模型名称

两张卡片在「今日用量」下方显示客户端最近上报的模型。Codex 读取当前会话日志的模型和推理档位；Claude 读取最近本地 Code / Cowork 日志，优先使用响应中的模型标识。日志缺失或无法确定时显示「模型未知」，不按 App 名称猜测。

Claude 卡兼容终端 Code、VS Code 和 Claude Desktop 本地 Code / Agent；**模型名来自最近一份可读取的日志，不是固定显示某一个客户端**。菜单和详情会注明模型来源：日志明确标记 Desktop 时显示 Desktop，明确标记 CLI 时显示终端；入口未注明时保留未知，不仅凭 `~/.claude/projects` 路径认定是终端。今日用量仍是两端可读取日志的合计，桌面普通聊天不在此范围。

两端均显示明确上报的思考等级。Claude 优先读取本轮覆盖值和响应等级，再读取会话 `effort`；例如日志为 `high` 时显示 `High`，窄时简写为 `H`。缺失时明确显示思考未知（窄时 `?`），不根据模型名称或思考 token 预算猜成 High。详情保留等级来源。

名称能放下时静止显示；放不下时先简化常见前缀、日期后缀和推理档位，例如 `gpt-6.1-sol · high` 可以简化为 `GPT6.1Sol H`，保留版本、系列和档位。仍超长时只在模型区域内缓慢往返滚动，开头和结尾各停留 1.5 秒。完整标识可在用量 / 状态详情中查看，也保留在辅助功能标签中。

![模型区域横向往返滚动演示，使用示例模型与示例用量](docs/images/model-scroll-v1.0.6.gif)

*长名称演示：只有右下角模型名滚动，状态、余量和今日用量保持不动。图中为示例模型及示例数据。*

仅超长名称启动低频动画；能放下、审批按钮展开、休眠、切出当前用户或系统开启「减少动态效果」时停止 / 暂停滚动。开启减少动态效果时显示静态截断文本，详情仍能查看全名。

客户端没有产生新日志时保留最近上报的模型；界面上刚改选但尚未使用的模型可能还无法读到。代理或兼容服务上报的标识也可能与客户端界面选择不同，本 App 不调用模型或账户 API 核实后端身份。

## 今日 token 用量

两张卡片右上角各自显示「今日 12.34M」之类的用量，**1M = 1,000,000 token**，统一保留两位小数。以 Mac 当前时区的今日 00:00 为起点，按日志中的上报时间归入当日，午夜自动切换；详情提供原始 token 数和起始时间。

- Codex 跨本机会话和归档日志统计累计计数的增量。会话跨午夜时减去午夜前基线，重复记录与同一会话的日志副本不重复计入，不把总计数逐条相加。
- Claude Code 包含子会话日志，按消息和 token 类别去重；统计输入、输出、缓存创建和缓存读取，跨午夜的流式消息只计新增量。Desktop Code / Cowork 使用 audit 日志的已上报结果汇总，并避免与覆盖的消息重复计入。尚未上报的 Cowork 用量需等待日志结果。
- 首次后台扫描显示「今日 …M」，没有可读取来源时显示「今日 —M」。有可读取来源且当日无用量时为「今日 0.00M」。小于 0.005M 会四舍五入显示 0.00M，详情保留原始数字。
- 这是本机可读取日志的统计，不能覆盖其他设备、没有日志的 Claude 普通聊天或全账户账单。历史扫描只执行一次，此后增量读取，并定期发现新日志；不调用模型或账户接口。

## 在 Touch Bar 上审批

当客户端发出审批，卡片显示「等你审批」。点按卡片可展开操作摘要以及「同意」「拒绝」；点按角色收起。菜单栏的「查看待审批操作」能查看完整请求参数。没有 Touch Bar 时，收到真实审批会弹出窗口。

**等待处理：** 两张卡分别提示审批，保留今日用量与模型信息。

![v1.0.6 等待审批的原生卡片演示](docs/images/approval-waiting-v1.0.6.png)

**展开操作：** 点卡片后显示操作摘要和「同意 / 拒绝」，点角色可收起。

![v1.0.6 展开的原生审批控件：操作摘要、同意、拒绝](docs/images/approval-actions-v1.0.6.png)

*以上为同一套生产版原生控件导出的审批演示，图中命令与数值均为示例，不会实际执行。*

**只有你明确点按「同意」才允许操作。** 约 43 秒未操作、主动返回客户端、App 不运行或连接不可用时，交回客户端自身的审批流程，不自动放行。这里不会修改客户端的权限模式，也不会把演示审批作为真实操作执行。

审批覆盖以客户端是否发出 Hooks 为准；不能接管所有 Codex app-server、ChatGPT 或 Claude Desktop 操作。**Cowork 支持状态检测和日志已上报用量，其独立审批流程尚未接入。** 无权限提示的操作也不会凭空生成审批。

<details>
<summary>早期实拍参考（旧版外观与已用量口径）</summary>

下面三张照片由作者提供，拍摄于早期版本。它们展示实体 Touch Bar 的使用位置与审批方式；当前版已增加今日 M 用量、模型 / 思考等级和剩余额度分隔，请以上方 v1.0.6 原生界面预览为准。

![早期实拍：实体 Touch Bar 上的双卡](docs/images/usage.jpg)

![早期实拍：等待审批](docs/images/approval-waiting.jpg)

![早期实拍：展开审批按钮](docs/images/approval-actions.jpg)

</details>

角色已恢复为早期截图中的蓝色圆头机器人和橙色 Clawd 风格。Clawd 对应 Claude Code 的角色；蓝色机器人尚未核实为 OpenAI 官方素材，不标为 GPT 官方 Logo。角色素材及第三方标识不纳入代码的 MIT 授权，详见[素材来源](Artwork/README.md)。本项目与 OpenAI、Anthropic、Apple 无隶属关系。

## 开机自启动、修复与卸载

- 首次打开默认通过 macOS 原生 `SMAppService` 注册**当前用户登录时自启动**，无需管理员权限。
- 菜单栏 **「登录时自动启动」** 可以开关；如果状态为「需在系统设置中允许」，点它可进入登录项设置。
- 审批未连接时，选 **「重新配置审批连接」**，再检查客户端的 Hooks 信任状态。
- 卸载时，先选 **「移除配置并退出…」**，再将 App 移到废纸篓。仅移除本应用的 Hook handlers，保留其他 Hooks、设置和会话。
- 配置变更前自动备份原文件到 `~/Library/Application Support/Codex Touch Bar/Backups/`；备份可能含个人设置，请自行妥善保管。应用不会自动上传备份或日志。

原开发版使用过 `~/Library/LaunchAgents/local.codex.touchbar.plist`。从该版本升级时先退出旧版，在源码目录运行 `python3 configure_autostart.py`，迁移到原生登录项，避免两个自启动入口并存；新用户不需要此步骤。

## 隐私与工作原理

本应用**无需提供 API Key，不调用模型或账户接口，不上传会话、配置或审批数据，不收集遥测，不监听网络端口**，也不增加模型调用。安装 Hooks 时会读取并保留原配置的其他字段，变更前的备份只保存在本机；备份可能含个人配置或敏感字段，请妥善保管。

读取本机 Codex 状态索引与会话日志、Claude Code token 日志，以及 Claude Desktop Cowork 生命周期记录。工具摘要和完整参数通过仅本用户可访问的 Unix socket 传递并在本机显示。退出或超时不会默认批准。配置脚本和应用都不会替你信任 Codex Hooks。

更多见[发布安全约定](docs/security.md)。

Touch Bar 的跨应用常驻展示使用 macOS 私有接口，系统更新后可能失效；菜单栏仍可查看和操作。Cowork 检测依赖客户端本机记录格式，也可能随版本变化。某些 macOS 版本或受管理设备可能需要额外权限；本项目不会自动修改系统安全设置。

自定义 `CODEX_HOME` 或 `CLAUDE_CONFIG_DIR` 时，需要从同一环境启动 App；Finder 和登录项默认使用 `~/.codex`、`~/.claude`。请把 App 放在稳定路径，移动后用「重新配置审批连接」更新 Hook 路径。

## 从源码构建

为兼容旧安装，内部 Bundle ID、可执行文件名与本机备份目录保留原标识。

从源码构建需要 Xcode Command Line Tools；生成 DMG / ZIP 还会使用 Python 3 标准库。安装已发布的 App 不需要这些开发工具。

```bash
git clone https://github.com/fengchang618gmail/ai-touchbar.git
cd ai-touchbar
./scripts/test.sh
./build.sh
# 输出 build/ai-touchbar.app，将它拖入 Applications 后打开
./scripts/package.sh
# 输出 dist/ 中的 Universal DMG、ZIP 及 SHA256SUMS.txt
```

`ARCHS=arm64 ./build.sh` 可仅编译本机架构。默认同时编译 `arm64` 和 `x86_64`，最低部署目标为 macOS 13。角色原文件在 `Artwork/mascots/`，`scripts/sprites.swift` 可原样导出至 `Resources/`；应用图标源文件在 `scripts/icon.swift`，可使用系统 Swift 重建。

有 Developer ID 证书时可通过 `CODE_SIGN_IDENTITY` 签名，配合已保存的 `NOTARY_PROFILE` 公证；未设置时只做 ad-hoc 签名，不会声称已经公证。GitHub Actions 的 CI 执行原生测试和 Universal 构建；手动 Release 工作流产出未经 Apple 公证的安装包。

## English quick start

A native macOS companion for Codex and Claude: activity, remaining quota and explicit approval controls on the Touch Bar, with a menu bar fallback on other Macs.

1. Download the Universal DMG from [Releases](https://github.com/fengchang618gmail/ai-touchbar/releases/latest).
2. Drag **ai-touchbar** into **Applications**, then open it there.
3. Hooks and launch at login are configured automatically. Review and trust the Codex hook in ChatGPT Settings → Hooks; restart or create a Claude Code session.

Requires macOS 13+. Intel and Apple Silicon binaries are included. This release is ad-hoc signed, **not Apple-notarized**; if macOS blocks it, use **System Settings → Privacy & Security → Open Anyway**. Core UI is currently in Chinese. Both cards show the last reported model and explicit reasoning effort (High/H, or unknown when unreported); long names are simplified first, then scroll within their own region. Claude model provenance is shown separately from aggregate daily usage. The updated README images are native-control renderings, with demonstrations labelled as sample data. No API keys, telemetry, network listener, Python or Homebrew required. Quota is shown as remaining percentages, not an estimated remaining token count. Used token totals are available only in details. Each card also shows today's local logged usage in M (one million tokens), starting at local midnight. Claude quota is shown as unknown, never inferred to be unlimited. Cowork usage is included when its audit result is reported; Cowork approvals remain unsupported. Only explicit approval permits an operation; timeout hands control back to the original client.

Code and original app icon: [MIT](LICENSE). Restored third-party character sprites and documentation photographs are excluded; see [artwork provenance](Artwork/README.md).
