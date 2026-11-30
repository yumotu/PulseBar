# PulseBar for Windows

Windows 版与 macOS 版是同一个产品、同一套视觉语言，但形态按 Windows 的习惯重新落位：
任务栏停靠条负责“一瞥”，托盘负责“入口”，弹出面板负责“细看”。

当前进度：v0.1 骨架（停靠条 + 托盘 + 采样 + 基准测试）。面板、应用排行、主窗口在
后续版本。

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

## 命令行

| 参数 | 作用 |
| --- | --- |
| `--benchmark [n]` | 连续采样 n 次（默认 30），打印耗时、内存、GDI 对象 |
| `--snapshot` | 打印一次采样 JSON，用于报障与 CI 冒烟 |
| `--interval <ms>` | 采样间隔，500–5000，默认 1000 |

## 指标口径

| 指标 | 数据源 | 与 macOS 版的差异 |
| --- | --- | --- |
| CPU | `NtQuerySystemInformation(SystemProcessorPerformanceInformation)`，按核求和后算占用 | 等价 |
| 内存 | `GlobalMemoryStatusEx`，已用 = 总量 − 可用 | 可用含待命页，与任务管理器“使用中”可能差几百 MB |
| 磁盘 | `GetDiskFreeSpaceExW`（系统盘） | macOS 用 Data 卷，这里用系统盘 |
| 网络 | `GetBestInterfaceEx` 选默认路由网卡 + `GetIfTable2` 64 位计数器 | 等价：不重复累计 VPN |
| 电池 | `GetSystemPowerStatus` | 台式机自动隐藏 |
| 温度 | 无可靠公开源 | 暂不提供，显示 `—`，不猜 |

首次采样、唤醒、切换网卡后的首个速率为 `—`；暂停时保留最后一次读数。这些行为与
macOS 版一致，因为它们是产品口径而不是实现细节。

## 已知限制

- 只支持任务栏在底部且水平的情况（顶栏、竖栏、自动隐藏都会让停靠条隐藏而不是猜位置）。
- 停靠条背景取主题色，不跟随任务栏自定义配色；做成半透明需要分层窗口，与 GDI 文字冲突。
- 任务栏右键菜单由 `Shell_TrayWnd` + `TrayNotifyWnd` 定位，Windows 大版本更新需回归。
- 托盘左键当前切换停靠条显示，v0.2 改为打开面板。

## 路线

- **v0.1**（当前）：停靠条 + 托盘 + 采样 + `--benchmark` / `--snapshot`。
- **v0.2**：弹出面板（四卡 + 网络 + 机器条）、应用排行、设置页。
- **v0.3**：主窗口（两列）、MSIX 打包、Authenticode 签名。
