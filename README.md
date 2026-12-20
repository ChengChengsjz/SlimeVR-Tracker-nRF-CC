# SlimeVR Tracker nRF（DIY ProMicro nRF52840 + LSM6DSV + QMC6309）

SlimeVR nRF 追踪器固件的自维护仓库：官方固件 + 可复现补丁集 + 构建脚本 + 技术文档。

本文只做**入口索引**，具体内容都在下列文件里（避免同一信息写两遍）。

## 我在找什么

| 想了解 | 去哪 |
|---|---|
| 目录布局、west 工作区、产物位置 | [docs/目录结构.md](docs/目录结构.md) |
| 工具链、环境变量、代理、环境坑 | [docs/编译环境.md](docs/编译环境.md) |
| 编译命令、烧录步骤、第三方板 | [docs/编译与烧录指南.md](docs/编译与烧录指南.md) |
| nRF Connect 侧边栏逐步操作（截图版） | [docs/GUI完整流程.md](docs/GUI完整流程.md) |
| 补丁集逐条说明、审计结论、冲突取舍 | [docs/补丁与代码审计报告.md](docs/补丁与代码审计报告.md) |
| 自检模块（`selftest` / `diag` / `pintest` / 假 IMU）判定表 | [SlimeVR-Tracker-nRF/src/selftest/README.md](SlimeVR-Tracker-nRF/src/selftest/README.md) |
| 刷写/调试工具（GUI + CLI） | [`SlimeVR-nRF-Tool\README.md`](file:///E:/Project/SlimeVR/SlimeVR-nRF-Tool/README.md) |
| 接收器固件 | `E:\Project\SlimeVR\!Firmware\SlimeVR-Tracker-nRF-Receiver-CC\` |
| 工作区整体导航 | `E:\Project\SlimeVR\AGENTS.md` |

## 三行快速开始

```powershell
cd E:\Project\SlimeVR\!Firmware\SlimeVR-Tracker-nRF-CC
scripts\build-official.ps1                          # → build\latest.uf2
E:\Project\SlimeVR\SlimeVR-nRF-Tool\SlimeVRTool.exe # 工具里选固件 → 刷入
```

细节见上面的文档，这里不重复。

## 仓库构成

| 路径 | 内容 |
|---|---|
| `SlimeVR-Tracker-nRF\` | 应用仓库（`src\`、`boards\`、`prj*.conf`） |
| `patches\tracker\` | 我们维护的补丁集，编号即应用顺序 |
| `scripts\` | 固件构建脚本（`apply-patches` / `build-official` / `build-fake` / `update-official`） |
| `docs\` | 技术文档 |
| `official_firmware\` | 官方原始 clone，只读参照 |
| `nrf\ zephyr\ modules\ nrfxlib\ bootloader\ test\ tools\` | west 管理的依赖，不要手改 |

## 许可

MIT，见 `SlimeVR-Tracker-nRF/LICENSE-MIT`。

## 上游与相关仓库

- **上游（本仓库是其 fork）**：[SlimeVR/SlimeVR-Tracker-nRF](https://github.com/SlimeVR/SlimeVR-Tracker-nRF)
- **本仓库**：[ChengChengsjz/SlimeVR-Tracker-nRF-CC](https://github.com/ChengChengsjz/SlimeVR-Tracker-nRF-CC)
- **接收器（dongle）固件**：[ChengChengsjz/SlimeVR-Tracker-nRF-Receiver-CC](https://github.com/ChengChengsjz/SlimeVR-Tracker-nRF-Receiver-CC)（fork 自官方接收器）
- **刷写 / 调试工具**：[ChengChengsjz/SlimeVR-nRF-Tool](https://github.com/ChengChengsjz/SlimeVR-nRF-Tool)
- **参考实现**：
  - [jitingcn/SlimeVR-Tracker-nRF](https://github.com/jitingcn/SlimeVR-Tracker-nRF) —— EXT 连续预取、看门狗 UF2 回落方案的来源
  - [SlimeVR/SlimeVR-Server](https://github.com/SlimeVR/SlimeVR-Server) —— HID / 协议对照

`main` 是我们自己的提交；`upstream-snapshot` 分支保留上游快照，便于对照。
