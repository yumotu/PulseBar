# PulseBar

原生 macOS 菜单栏系统监控，Swift + SwiftUI + AppKit，中文界面，MIT 开源许可。

## 使用

在 Mac 上克隆源码并安装，首次安装会自动编译：

```sh
git clone https://github.com/yumotu/PulseBar.git
cd PulseBar
bash Scripts/install.sh
```

安装脚本将应用复制到 `~/Applications/PulseBar.app` 并启动。已构建时也可直接双击 `dist/PulseBar.app`。PulseBar 常驻屏幕顶部菜单栏，不显示 Dock 图标。点击顶部的波形和数值展开监控面板，右键打开快捷菜单；退出按钮位于面板右下角。按住 ⌘ 可以拖动菜单栏项目的位置。

默认显示 CPU、内存、GPU、启动磁盘已用百分比和网络上下行速率。在偏好设置中可逐项隐藏、开启紧凑排列、选择 0.5 / 1 / 2 / 5 秒刷新，以及开启登录启动。所有显示项都关闭时仍保留波形图标。登录启动默认关闭；启用时如 macOS 要求授权，面板会提供系统登录项设置入口。

## 应用占用排行与报告（1.1.0）

点击面板底部的“应用排行”，或直接点击 CPU / 内存卡片，查看前 10 个应用与进程组。支持按 CPU、内存、磁盘读写总速率切换排序，显示应用图标、合并进程数及当前数值。菜单栏右键也有“应用占用排行”入口。

“复制报告”会把当前三个指标的排行、采样时间、系统概况、PID 与可读取进程数量复制到剪贴板。报告只在点击时生成，不主动发送或写入文件。

采集使用 macOS `libproc` 的 `proc_pid_rusage`：CPU 的 Mach ticks 转成纳秒后计算区间占用；内存使用 `physical footprint`；磁盘使用进程实际磁盘 I/O 字节差值。CPU **100% 表示占满一个逻辑核心**，多核应用可以超过 100%，与总览的整机百分比口径不同。

相同外层 `.app` 下的辅助进程合并。可从父进程链识别归属的命令行进程计入父应用，其余按可执行文件分组。新进程、PID 重用、暂停恢复、唤醒后的首个速率显示 `—`；无法读取的进程会计数提示。排行最短每 2 秒采样一次；总览刷新间隔大于 2 秒时，排行跟随该间隔。内存分组加总不等于整机已用内存。

## 模型额度（1.2.0）

面板第三页“模型额度”汇总本机各提供方还能用多少。所有数据都是只读的：

| 来源 | 取法 | 能读到什么 |
| --- | --- | --- |
| 谷歌反重力 | 运行 `agy --print /usage --output-format json` | 分组 × 每周 / 5 小时窗口的剩余比例与重置时间 |
| Codex（ChatGPT 套餐） | `GET https://chatgpt.com/backend-api/wham/usage`，凭据取自 `~/.codex/auth.json` | 5 小时与每周两个账户级窗口、重置券数量、受限模型的恢复时间 |
| DeepSeek 官方 API | `GET https://api.deepseek.com/user/balance`，key 从 cc-switch 数据库只读取出 | 每个 key 的余额 |
| 其他提供方 | 只读查询 cc-switch 的 `proxy_request_logs` | 近 24 小时按模型的请求数、tokens 与失败数；这类来源没有额度接口 |

- 反重力按分组计额度，同组模型共用（Gemini 4 Neon / Carbon / Hydrogen / Orchestrator 为一组，Antigravity 里的 Claude 与 GPT 模型为另一组）；Codex 的模型共用一个账户级额度。
- 凭据只在内存中使用，只发往上面列出的官方接口，不写盘、不写日志，不出现在诊断、报告或界面文字里。PulseBar 不刷新、不改写任何登录态；登录过期时提示到对应应用重新登录。
- 刷新：Codex、DeepSeek 与其他提供方每 5 分钟，反重力每次查询约 6 秒、每 30 分钟一次；打开面板或点击刷新按钮时按需刷新，暂停采集时停止自动刷新。反重力的查询日志写入 `~/Library/Caches/local.pulsebar.monitor/`，不在它自己的目录里累积。
- 菜单栏可开启“模型额度”项（默认关闭），显示所有订阅窗口里最紧的剩余百分比；未开启时只在打开面板时刷新。
- 本机未登录 Claude 官方套餐，因此不显示官方额度；不提供额度接口的来源只显示已用量。

### 额度提醒（1.2.1）

- 剩余额度每跨过 75% / 50% / 25% / 10% / 5% 各用系统通知提醒一次，用尽时再提醒一次；每个重置周期、每个窗口最多六次。一次刷新跳过多档时合并成一条，正文始终写实际剩余比例与重置时间，例如“Google Antigravity · 5 小时 剩余 24%，30 分钟后重置”。
- 只用新取的订阅数据判定：离线、失败、加载中或占位状态不触发；Quit 后重启不会重复提醒。窗口重置（重置时间变化，或剩余比例明显回升）后重新计一次。
- 默认开启，可在偏好设置 →“额度提醒”关闭。“发送测试提醒”会请求系统通知权限并立即发一条示例；若曾拒绝，需在系统设置 → 通知中允许 PulseBar。Demo 与截图模式不会读写已提醒记录。

### 对话消耗（1.3.0）

- 额度页底部统计“今天 / 近 7 天”的 token 消耗，按应用与模型分组。来源都是本机已有记录：
  - Claude Code：`~/.claude/projects/**/*.jsonl` 的 assistant 消息，按 `message.id` 去重并保留用量最大的一条；
  - Codex：`~/.codex/sessions/**/*.jsonl` 的 `token_count` 增量，输入扣除缓存命中部分；
  - Antigravity / dsh：cc-switch `proxy_request_logs` 中 `agy_session` / `dsh_session` 的请求行。不使用 proxy 行，避免与这两个应用自身的会话记录重复。
- 输入为未命中缓存的输入 token，缓存读取单列；“轮次”是各来源自己记录的消息 / 模型调用 / 请求数，同一会话可能使用多个模型。
- 首次统计解析近 7 天变更过的会话文件（本机十几秒），之后按文件修改时间与大小缓存到 `~/Library/Caches/local.pulsebar.monitor/conversation-index.json`，只重读变化的文件（约 0.1–0.4 秒）。只读取用量字段，不读取对话正文，也不新增网络请求。
- 打开面板、切换周期或点击刷新时，上一次的结果继续显示，新的统计在后台进行，完成后才替换（1.6.1）；切换周期直接显示同一次读取得到的另一个周期的结果，上一次读取超过 5 分钟才会重新读取。应用启动后先显示当天保存的上一次结果。面板关闭时不统计。文件缺失或个别来源读取失败时会显示其余数据，并列出失败原因。

### 每日折算费用（1.4.0）

- 对话消耗顶部把用量按**各厂商官方 API 的公开标价**折算成美元：今日或近 7 天总额、近 7 天每日柱状图，以及每个模型行各自的费用。金额表示“同样的 token 按官方 API 计费会是多少”；订阅套餐与 cc-switch 网关内的实际用量不按此扣费，也不做汇率换算。
- 标价取自各厂商定价页的标准档位（截至 2026-12-03），按每条请求各自的时刻与长度计价：

| 提供方 | 来源 |
| --- | --- |
| OpenAI | developers.openai.com/api/docs/pricing |
| Google | aistudio.google.com/docs/pricing |
| DeepSeek | api-docs.deepseek.com/quick_start/pricing |
| 智谱 | docs.z.ai/guides/overview/pricing |
| 阿里云百炼 | alibabacloud.com/help/en/model-studio/model-pricing |
| Anthropic | Claude API 官方模型定价 |

- 计费规则：
  - OpenAI GPT-6 系列单次 prompt 超过 272K token 时，整条请求按长上下文档位计价；Claude Haiku 5.5 超过 100K token 时同理；
  - Anthropic 缓存写入按输入价的 1.25×（Opus 5.5 $5.00/M、Sonnet 5.5 $2.50/M、Haiku 5.5 $0.125/M）；
  - DeepSeek 在工作日北京时间 09:00–12:00 与 14:00–18:00 为标准价，其余时段半价；不识别法定节假日；
  - 模型名先转小写、去掉网关前缀（如 `vendor/`）与思考档位后缀，再查价；
  - Qwen4-Max / Qwen3.8-Flash 的缓存读取没有公开标价：这部分不计入，总额与相关模型前标“≥”；
  - 表里没有的模型标记“未定价”并在脚注列出，不猜测价格（本机记录里出现过 `gemini-4-hydrogen-tiered-*`）。
- 单价表在 `Sources/PulseCore/ModelPricing.swift`，改价只需改这一处；`bash Scripts/check.sh` 覆盖模型名归一化、长上下文 / 峰谷价 / 缓存写入价规则与金额格式。

### 响应速度（1.5.0）

- 对话消耗顶部显示最近 10 分钟的响应情况，不随“今天 / 近 7 天”切换：

| 指标 | 含义 |
| --- | --- |
| 速度 | 窗口内所有请求的输出 token，平均到每分钟 |
| TTFT | 从发出请求到收到第一个 token 的时间，取中位数 |
| 解码速度 | 收到第一个 token 之后每秒生成的 token 数，按输出长度加权，长回复比短回复影响大 |

- 窗口内有多个模型时逐个列出请求次数、TTFT 与解码速度；同一模型被多个应用使用时才标出应用名。
- 安装了 cc-switch 时，计时取自它的请求日志（`proxy_request_logs`）；没有安装时见 1.6.0 一节：`first_token_ms` 是首 token 延迟，`latency_ms` 是整条请求耗时，两者之差是解码时间；`duration_ms` 目前全为空，不使用。
- 只有流式请求记录首 token。非流式请求计入速度，不计入 TTFT 与解码速度，标题栏写明“N 次有计时”；回复只有一个 token 或一次性到达时测不出解码速度，显示“—”。不经过 cc-switch 的请求不会出现。
- Codex 的会话行与它的 `proxy` 行是同一批请求，只读 `proxy` 行和 Antigravity、dsh 的会话行；失败的请求与没有任何 token 的空请求不计入。
- 面板打开期间每 30 秒重新读取一次（只查询网关里最近 10 分钟的行，不解析会话文件），点击刷新按钮也会更新；面板关闭后不再查询。


### 安装检测与不依赖 cc-switch（1.6.0）

- 启动时和每次打开面板时检测本机安装了哪些工具，只显示用得上的项目。设置页的“探测项目”列出检测结果，并可点“重新检测”；`Scripts/install.sh` 安装结束时运行 `--detect` 并打印同样的结果。

| 工具 | 判定依据 | 带来的项目 |
| --- | --- | --- |
| Claude Code | `~/.claude` | 对话消耗 |
| Codex | `~/.codex` | Codex 额度卡片、对话消耗 |
| Antigravity | `~/.gemini/antigravity`、`Antigravity.app` 或 `agy` 命令 | Google Antigravity 额度卡片、对话消耗 |
| dsh | `~/.dsh` | 对话消耗 |
| cc-switch | `~/.cc-switch/cc-switch.db` | DeepSeek 与“其他提供方”卡片；对话消耗和响应速度改读 cc-switch 的日志 |

- cc-switch 只在安装时使用。没有它时，对话消耗改从各工具自己的记录统计：Antigravity 读 `~/.gemini/antigravity/conversations/*.db`（WAL 模式的数据库，原地只读打开或读临时副本，不改动原文件），dsh 读 `~/.dsh/sessions` 下压缩的会话文件（用仓库内置的 zstd 解压），Codex 和 Claude Code 的读法不变。DeepSeek 余额和“其他提供方”用量只有 cc-switch 这一个来源，没有安装时不显示这两张卡片。
- 响应速度同样分两种。有 cc-switch 时取它转发的请求；没有时，Antigravity 和 dsh 的每次请求都有首 token 时间和结束时间，Codex 只有每一轮的首 token 延迟（`task_complete.time_to_first_token_ms`，没有解码速度），Claude Code 的记录不含计时，只把输出量计入速度。
- Antigravity 的会话库只用编号记录模型，编号与名称的对照表在 `AntigravityRecords.modelNames`。表里没有的编号显示为“模型 #编号”并按未定价处理，不猜名称和价格。
- 两边的数字不会完全相同，这是正常的：已经删除的会话只留在 cc-switch 的日志里，本地库里没有；不经过 cc-switch 的请求只出现在本地库里。

## 指标

| 指标 | 采集方式与含义 |
| --- | --- |
| CPU | `host_processor_info` 相邻采样的 tick 差值；总占用、用户/系统占用、各逻辑核心 |
| 内存 | `host_statistics64`，使用量扣除可回收文件页与可清除页，压缩部分按物理占用计算；显示压力、交换空间 |
| GPU | `IOAccelerator` 驱动 `PerformanceStatistics`；多 GPU 显示可读取设备中的最高负载；不支持显示 `—` |
| 磁盘 | Data 卷 `statfs` 实际可用空间，不把可清理空间算作空闲；内置 `IOBlockStorageDriver` 的读写字节差值 |
| 网络 | SystemConfiguration 主路由网卡；`NET_RT_IFLIST2` 64 位收发计数器；避免将物理网卡和 VPN 重复相加 |
| 电池 | IOPowerSources 电量、充电和接入电源状态；台式机自动隐藏 |
| 模型额度 | 谷歌反重力 / Codex / DeepSeek 余额 / cc-switch 已用量；只读凭据，请求各提供方的官方用量接口 |
| 其他 | 两分钟趋势、开机运行时长、系统温控状态、活动监视器入口 |

刚启动、唤醒、切换网卡、恢复采集后的首次速率显示 `—`，下次采样即开始计算。暂停时保留最后一份数据，状态明确显示“已暂停”。网络“本次运行累计”只累计有效采样期间的差值，暂停和睡眠间隙不补算。内存数字的四舍五入、文件缓存口径可能与其他工具不同。

系统指标在串行后台队列采集，不运行 shell 监控命令，不要求 sudo，无遥测；除模型额度页访问上面列出的官方用量接口外没有网络请求。GPU 驱动字段随硬件和系统版本变化，本机 Apple M1 读数已纳入实际验证；没有数据时不会用模拟值代替。当前安装包针对 Apple Silicon 构建，源代码最低系统版本为 macOS 13；其他硬件需在对应机器重新构建并验证。

## 构建与验证

需要 macOS 与 Swift 6.0 或更新的 Xcode Command Line Tools。无需完整 Xcode 项目或外部依赖；仓库内附带 zstd 的解压部分源码（BSD 许可，见 `Sources/CZstd/zstd/LICENSE`）。

```sh
bash Scripts/check.sh
bash Scripts/build.sh
dist/PulseBar.app/Contents/MacOS/PulseBar --diagnose --samples 3
dist/PulseBar.app/Contents/MacOS/PulseBar --quota-diagnose
dist/PulseBar.app/Contents/MacOS/PulseBar --report
open dist/PulseBar.app
```

`check.sh` 使用 Swift Testing，并自动处理仅安装 Command Line Tools 时的框架搜索路径。`build.sh` 生成图标、应用包并进行本机 ad hoc 签名；不包含 Apple Developer ID 签名和公证，面向本机使用。分发给其他电脑前应使用自己的 Developer ID 重新签名并公证。

诊断模式输出真实采样 JSON，不启动图形界面；`--quota-diagnose` 读取各来源当前的额度并输出 JSON（不含凭据与账号信息）。截图模式用真实采样渲染 SwiftUI 面板：

```sh
dist/PulseBar.app/Contents/MacOS/PulseBar --preview /tmp/PulseBar-preview.png
dist/PulseBar.app/Contents/MacOS/PulseBar --show-apps --preview /tmp/PulseBar-applications.png
dist/PulseBar.app/Contents/MacOS/PulseBar --show-quota --preview /tmp/PulseBar-quota.png --preview-wait 15
dist/PulseBar.app/Contents/MacOS/PulseBar --show-quota --consumption-period week --preview /tmp/PulseBar-quota-week.png --preview-wait 15
dist/PulseBar.app/Contents/MacOS/PulseBar --show-settings --preview /tmp/PulseBar-settings.png --preview-height 1080
dist/PulseBar.app/Contents/MacOS/PulseBar --status-preview /tmp/PulseBar-status.png --fixture normal
dist/PulseBar.app/Contents/MacOS/PulseBar --quota-alerts-check --fixture normal
dist/PulseBar.app/Contents/MacOS/PulseBar --conversation-diagnose --period today
dist/PulseBar.app/Contents/MacOS/PulseBar --conversation-diagnose --period week --at 2026-12-01T15:59:59Z
dist/PulseBar.app/Contents/MacOS/PulseBar --pace-diagnose
dist/PulseBar.app/Contents/MacOS/PulseBar --conversation-diagnose --period week --local-records
dist/PulseBar.app/Contents/MacOS/PulseBar --pace-diagnose --local-records
dist/PulseBar.app/Contents/MacOS/PulseBar --local-records-check
dist/PulseBar.app/Contents/MacOS/PulseBar --conversation-switch-check
bash Scripts/quota-preview.sh
dist/PulseBar.app/Contents/MacOS/PulseBar --quota-demo
dist/PulseBar.app/Contents/MacOS/PulseBar --quota-demo --environment withoutCcSwitch
dist/PulseBar.app/Contents/MacOS/PulseBar --detect
```

`--pace-diagnose` 读取网关最近 10 分钟的请求计时并输出 JSON（可加 `--at` 指定窗口结束时刻）。`--local-records` 让诊断命令和截图按“没有安装 cc-switch”读取；`--local-records-check` 把各工具自己的记录与 cc-switch 的日志按会话和秒逐条配对，输出模型、token 和计时一致的条数。`--conversation-switch-check` 读取真实记录并切换统计周期，输出一次读取的用时，以及切换和刷新期间屏幕上显示的是哪一次的结果。`quota-preview.sh` 用假数据渲染额度页的每个状态；`--quota-demo` 打开用假数据驱动的交互式面板，可在正常、空、加载、离线、失败、登录过期、边界等场景间切换。`--quota-alerts-check` 对一组假数据跑两遍提醒规则并输出 JSON：第一遍是应当发出的提醒，第二遍应为空，用于确认同一数值不会重复提醒；它不发送通知、不写入已提醒记录。

`--detect` 探测本机安装了哪些工具（Claude Code、Codex、Antigravity、dsh、cc-switch）并输出额度页保留的项目，`Scripts/install.sh` 安装结束时也会运行一次。预览与 Demo 可加 `--environment <complete|withoutCcSwitch|withoutCodex|claudeCodeOnly|bare>`，按另一台机器的安装情况查看保留的项目。

## 代码

- `Sources/PulseCore`：数据模型、系统采集、差值计算、格式化；模型额度的数据结构与各来源的解析；安装检测；对话消耗的记录、聚合、官方单价，以及 Claude Code、Codex、Antigravity、dsh 各自记录的解析；最近 10 分钟响应速度的计时规则。
- `Sources/CPlatform`：主路由接口的 64 位网络计数器。
- `Sources/CZstd`：Zstandard v1.5.7 的解压部分源码，读取 dsh 的压缩会话文件。
- `Sources/PulseBar`：菜单栏、中文面板、偏好设置、登录启动；模型额度的取数（凭据读取、官方用量接口、agy 子进程、cc-switch 只读查询）；按安装检测的结果选择会话记录的来源，会话文件的增量索引，以及 cc-switch 会话行与请求计时的只读查询。
- `Tests/PulseCoreTests`：计数器回绕、重置、内存口径、真实硬件采样；额度解析与格式化、提醒阈值、安装检测、zstd 解压、各工具会话记录的解析、对话消耗聚合与响应速度测试。

GPU 字段参考 [Stats](https://github.com/exelban/stats)（MIT），dsh 会话文件的解压使用 [Zstandard](https://github.com/facebook/zstd)（BSD），许可见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
