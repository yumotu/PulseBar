# PulseBar for Windows

Windows 版与 macOS 版是同一个产品、同一套视觉语言，但形态按 Windows 的习惯重新落位：
任务栏停靠条负责“一瞥”，托盘负责“入口”，弹出面板负责“细看”。

当前进度：1.6.1，未签名预览版——已升级为默认**可拖动圆角悬浮框**（仍可切换回任务栏停靠条），
并包含面板、主窗口、应用排行、GPU 计数、Caps Lock 手势、全屏暂停、设置页与开机自启。

## 为什么是 C++ / Win32 / GDI

“控制自身占用”是这个程序的第一需求，语言选择服从它：

| 方案 | 空闲私有内存 | 启动 | 说明 |
| --- | --- | --- | --- |
| .NET 8 + WPF | 55–75 MB | 秒级 | 渲染管线与运行时对本用途是纯开销 |
| .NET 8 + WinForms | 25–40 MB | ~1 s | 可用，但仍被运行时托底 |
| **C++ / Win32 / GDI** | **8–14 MB** | 毫秒级 | 本实现；静态 CRT、单 exe、无运行时依赖 |

参考：同类工具 TrafficMonitor 也是 Win32 路线，常驻约 10–15 MB。

## 占用预算

| 项 | 预算 | 怎么保证 |
| --- | --- | --- |
| 采样单次耗时 | ≤ 300 µs | 每类指标一次系统调用；不用 WMI、不用 PDH、不枚举进程 |
| 常驻 CPU | ≤ 0.2%（1 Hz） | 数值无变化不重绘；重绘只提交变化的那一列 |
| 私有内存 | ≤ 15 MB | 采样缓冲复用；无第三方库；无 XAML/JS 运行时 |
| 句柄 / GDI 对象 | 稳定不增长 | 字体、画刷、缓冲位图随 DPI 变化重建，其余复用 |
| 空闲唤醒 | 每秒 1 次 + 每 2 秒一次定位轮询 | 两个定时器，没有动画、没有 60 Hz 重绘 |

`--benchmark` 会打印实测的采样耗时、工作集、私有内存和 GDI 对象数；CI 与发布说明都以
它为准，而不是口头承诺。

## 结构

```
windows/
├── src/
│   ├── format.*      数字格式化（与 macOS 的 MetricFormat 规则一致）
│   ├── geometry.*    停靠条定位的纯函数（可在任意平台单测）
│   ├── metrics.h     CPU / 速率差值与回绕、重置处理
│   ├── sampler.*     Win32 采样层（NtQuery、GlobalMemoryStatusEx、GetIfTable2…）
│   ├── strip.*       停靠条窗口（定位、双缓冲、按列失效）
│   ├── taphold.h     点按 / 长按判定（纯逻辑，可单测）
│   ├── hook.*        WH_KEYBOARD_LL 钩子线程 + 手势动作队列
│   ├── ime.*         中英文切换策略、大写注入、完整性检查
│   ├── settings.*    HKCU 配置读写
│   ├── fullscreen.*  全屏游戏 / 演示模式检测
│   ├── main.cpp      托盘、菜单、单实例、工作线程、命令行
│   └── messages.h    进程内消息号
└── tests/tests.cpp   纯逻辑测试（99% 的分支不依赖 Windows）
```

分层与 macOS 仓库一致：纯逻辑（可单测）/ 平台采样 / 界面。`geometry` 与 `format` 不引用
`windows.h`，因此同一份测试可以在 macOS 上用 clang 跑：

```sh
clang++ -std=c++17 -Wall -Wextra -Werror -I windows/src \
  windows/tests/tests.cpp windows/src/format.cpp windows/src/geometry.cpp -o /tmp/pb_tests \
  && /tmp/pb_tests
```

## 构建

需要 Windows + Visual Studio 2022（含 C++ 工作负载）+ CMake ≥ 3.20：

```powershell
cmake -S windows -B windows/build -A x64
cmake --build windows/build --config Release
ctest --test-dir windows/build -C Release --output-on-failure
windows\build\Release\PulseBar.exe
```

macOS 上无法编译 Win32 部分；CI（`.github/workflows/windows.yml`）承担这一环，只有
`windows/**` 变动时触发。

## 界面

| 表面 | 内容 | 打开方式 |
| --- | --- | --- |
| 停靠条 | 一行数字：CPU / 内存 / 磁盘 / 上下行 | 常驻任务栏 |
| 面板 | 四张指标卡 + 网络卡 + 应用排行 + 机器条，424×700 | 点托盘图标，或托盘菜单「打开面板」 |
| 主窗口 | 同样的卡片在左列，应用排行常驻右栏，可缩放 | 托盘菜单「打开主窗口」，最小 760×540 |
| 设置 | 阈值、点按/长按动作、切换方式、全屏暂停、开机自启 | 托盘菜单「设置…」 |

面板和主窗口共用同一个渲染器（`dashboard.cpp`）和同一套布局函数（`layout.cpp`，纯整数运算，
在 `tests` 里断言不重叠、不越界、随 DPI 缩放），所以两个表面的数字和排版不会各走各的。

应用排行每 2 秒采样一次（`NtQuerySystemInformation(SystemProcessInformation)` 一次调用拿全部进程，
不逐个 OpenProcess），按可执行文件聚合，CPU 100% = 占满一个逻辑核心；行首图标按可执行文件路径
懒加载并缓存，同一个 exe 只解析一次路径。

GPU 卡片显示最忙那块适配器的 3D 利用率，数据来自 PDH 的 `\GPU Engine(*engtype_3D)\Utilization Percentage`，
按适配器（LUID）求和、取最大值，每 2 秒采一次；显卡名来自 `EnumDisplayDevices`。驱动不发布该计数器时显示 `—`。

主窗口会记住上次的位置和大小（存 `HKCU\Software\PulseBar`）；如果那块屏幕已经不在，会退回屏幕中央。

## 命令行

| 参数 | 作用 |
| --- | --- |
| `--benchmark [n]` | 连续采样 n 次（默认 30），打印耗时、内存、GDI 对象 |
| `--snapshot` | 打印一次采样 JSON，用于报障与 CI 冒烟 |
| `--interval <ms>` | 采样间隔，500–5000，默认 1000 |
| `--ime-info` | 打印检测到的拼音切换键、布局数、解析后的切换方式、是否受限权限 |
| `--version` | 打印版本号 |

## Caps Lock 与全屏暂停

两个默认开启的行为，都可以在托盘右键里单独关掉：

| 操作 | 行为 |
| --- | --- |
| 点按 Caps Lock | 切换中英文；大写灯亮着时点按是先关灯（macOS 手感） |
| 按住 Caps Lock ≥ 300 ms | 开关大写，到阈值立即生效，不用等松手 |
| 全屏游戏 / 演示模式 | 停掉采样与停靠条重绘，退出全屏后自动恢复 |

手势判定、钩子模型和切换策略都移植自 [MacCaps](https://github.com/yumotu/MacCaps)（同一作者，MIT），
用 Win32 重写；判定规则放在 `taphold.h`，是纯逻辑，和原实现同一套边界。

中英文切换方式（托盘菜单里改，存 `HKCU\Software\PulseBar\ImeMethod`）：

| 方式 | 说明 |
| --- | --- |
| 自动（默认） | 读微软拼音的 `English Switch Key`：0→Shift、1→Ctrl、2→无（有第二套布局就换布局，否则 Ctrl+空格）；读不到→Shift |
| Shift / Ctrl | 注入一次轻按 |
| Ctrl+空格 / Win+空格 | 注入对应热键 |
| 键盘布局 | 给前台窗口发 `WM_INPUTLANGCHANGEREQUEST`，不依赖任何热键 |

设计上和 MacCaps 保持一致的三条：注入的按键带 `'MACC'` 签名，钩子见到就放行（否则会吞掉自己）；
判定在钩子线程做、动作排到独立线程执行（钩子里调 `SendInput` 有死锁风险且会拖慢输入）；
按下期间到阈值就触发长按，而不是等松手。

## 指标口径

| 指标 | 数据源 | 与 macOS 版的差异 |
| --- | --- | --- |
| CPU | `NtQuerySystemInformation(SystemProcessorPerformanceInformation)`，按核求和后算占用 | 等价 |
| 内存 | `GlobalMemoryStatusEx`，已用 = 总量 − 可用 | 可用含待命页，与任务管理器“使用中”可能差几百 MB |
| 磁盘 | `GetDiskFreeSpaceExW`（系统盘） | macOS 用 Data 卷，这里用系统盘 |
| 网络 | `GetBestInterfaceEx` 选默认路由网卡 + `GetIfTable2` 64 位计数器 | 等价：不重复累计 VPN |
| GPU | PDH `\GPU Engine(*engtype_3D)\Utilization Percentage`，按适配器求和后取最忙的一个，每 2 秒一次 | 与 macOS 一样显示最高负载设备；驱动不发布计数器时显示 `—` |
| 电池 | `GetSystemPowerStatus` | 台式机自动隐藏 |
| 温度 | 无可靠公开源 | 暂不提供，显示 `—`，不猜 |

首次采样、唤醒、切换网卡后的首个速率为 `—`；暂停时保留最后一次读数。这些行为与
macOS 版一致，因为它们是产品口径而不是实现细节。

## 已知限制

- 只支持任务栏在底部且水平的情况（顶栏、竖栏、自动隐藏都会让停靠条隐藏而不是猜位置）。
- 以低完整性（沙箱）启动时不安装键盘钩子：Windows 会丢弃注入的按键，继续吞键会让 Caps Lock 变成死键。
- 管理员权限的窗口（任务管理器、部分安装程序）收不到注入的按键，这是 UIPI 的限制，不是程序缺陷。
- 带内核反作弊的游戏会过滤模拟按键，此时点按切中英可能无效；建议这类游戏里关掉 Caps Lock 增强。
- 「键盘布局」方式要求系统里至少装了两套键盘布局；「Shift」方式在个别应用里会带出选区副作用。
- 停靠条背景取主题色，不跟随任务栏自定义配色；做成半透明需要分层窗口，与 GDI 文字冲突。
- 任务栏右键菜单由 `Shell_TrayWnd` + `TrayNotifyWnd` 定位，Windows 大版本更新需回归。
- 排行没有进程级磁盘 IO，只有 CPU 与内存两个排序维度。

## 路线

- **v0.2.0**（当前）：停靠条 + 面板 + 主窗口 + 应用排行（图标、CPU/内存排序）+ GPU 计数 +
  Caps Lock 手势 + 全屏暂停 + 设置页 + 开机自启 + 窗口位置记忆。
- **下一版**：进程级磁盘 IO、面板里直接切排序、多显示器下选择停靠条所在屏幕、MSIX 打包与
  Authenticode 签名。
