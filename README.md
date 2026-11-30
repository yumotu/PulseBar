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

## 指标

| 指标 | 采集方式与含义 |
| --- | --- |
| CPU | `host_processor_info` 相邻采样的 tick 差值；总占用、用户/系统占用、各逻辑核心 |
| 内存 | `host_statistics64`，使用量扣除可回收文件页与可清除页，压缩部分按物理占用计算；显示压力、交换空间 |
| GPU | `IOAccelerator` 驱动 `PerformanceStatistics`；多 GPU 显示可读取设备中的最高负载；不支持显示 `—` |
| 磁盘 | Data 卷 `statfs` 实际可用空间，不把可清理空间算作空闲；内置 `IOBlockStorageDriver` 的读写字节差值 |
| 网络 | SystemConfiguration 主路由网卡；`NET_RT_IFLIST2` 64 位收发计数器；避免将物理网卡和 VPN 重复相加 |
| 电池 | IOPowerSources 电量、充电和接入电源状态；台式机自动隐藏 |
| 其他 | 两分钟趋势、开机运行时长、系统温控状态、活动监视器入口 |

刚启动、唤醒、切换网卡、恢复采集后的首次速率显示 `—`，下次采样即开始计算。暂停时保留最后一份数据，状态明确显示“已暂停”。网络“本次运行累计”只累计有效采样期间的差值，暂停和睡眠间隙不补算。内存数字的四舍五入、文件缓存口径可能与其他工具不同。

采集在串行后台队列执行，不运行 shell 监控命令，不要求 sudo，无遥测，无远程依赖。GPU 驱动字段随硬件和系统版本变化，本机 Apple M1 读数已纳入实际验证；没有数据时不会用模拟值代替。当前安装包针对 Apple Silicon 构建，源代码最低系统版本为 macOS 13；其他硬件需在对应机器重新构建并验证。

## 构建与验证

需要 macOS 与 Swift 6.0 或更新的 Xcode Command Line Tools。无需完整 Xcode 项目或第三方包。

```sh
bash Scripts/check.sh
bash Scripts/build.sh
dist/PulseBar.app/Contents/MacOS/PulseBar --diagnose --samples 3
dist/PulseBar.app/Contents/MacOS/PulseBar --report
open dist/PulseBar.app
```

`check.sh` 使用 Swift Testing，并自动处理仅安装 Command Line Tools 时的框架搜索路径。`build.sh` 生成图标、应用包并进行本机 ad hoc 签名；不包含 Apple Developer ID 签名和公证，面向本机使用。分发给其他电脑前应使用自己的 Developer ID 重新签名并公证。

诊断模式输出真实采样 JSON，不启动图形界面。截图模式用真实采样渲染 SwiftUI 面板：

```sh
dist/PulseBar.app/Contents/MacOS/PulseBar --preview /tmp/PulseBar-preview.png
dist/PulseBar.app/Contents/MacOS/PulseBar --show-apps --preview /tmp/PulseBar-applications.png
```

## 代码

- `Sources/PulseCore`：数据模型、系统采集、差值计算、格式化。
- `Sources/CPlatform`：主路由接口的 64 位网络计数器。
- `Sources/PulseBar`：菜单栏、中文面板、偏好设置、登录启动。
- `Tests/PulseCoreTests`：计数器回绕、重置、内存口径、真实硬件采样测试。

GPU 字段参考 [Stats](https://github.com/exelban/stats)，相关 MIT 许可见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
