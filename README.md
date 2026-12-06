# SlimeVR-Tracker-nRF-CC

ChengCheng 的 SlimeVR nRF52840 Tracker 固件工作区：**官方固件 + 补丁**，面向 DIY ProMicro + LSM6DSV + QMC6309 堆叠模块。

本目录同时是 **west 工作区**（`SlimeVR-Tracker-nRF` 应用仓库 + NCS v3.1.1 的 nrf/zephyr/modules）和 **VSCode 工作区**（`.code-workspace` + `.vscode` 任务）。

## 目录结构

```
SlimeVR-Tracker-nRF-CC/
├─ SlimeVR-Tracker-nRF/     官方应用仓库（west 管理，打补丁后参与编译）★
├─ official_firmware/       官方代码的干净 clone，仅作参考/对拍，不参与编译
├─ patches/tracker/         补丁集（按文件名顺序应用）
├─ scripts/                 构建 / 打补丁 / 刷写 / 串口脚本
├─ docs/                    编译环境、目录结构、GUI 流程、fork EXT 规范等
├─ build/                   编译输出（git 忽略）：latest.uf2 / latest.hex / 带时间戳的 uf2 / build-info.txt
│  └─ .work/               west/CMake 构建树（缓存与目标文件，体积大）
├─ .vscode/                 VSCode 任务与设置
├─ SlimeVR-Tracker-nRF-CC.code-workspace
├─ nrf/ zephyr/ modules/ nrfxlib/ bootloader/ tools/ test/   NCS SDK（west 管理，git 忽略）
└─ .west/                   west 工作区元数据（git 忽略）
```

## 环境要求

| 组件 | 版本/路径 |
|---|---|
| nRF Connect SDK 工具链 | `C:\ncs\toolchains\c1a76fddb2`（NCS **v3.1.1**） |
| VSCode 插件 | nRF Connect Extension Pack、C/C++、CMake Tools |
| nrfutil | nRF Connect for VS Code 自带（脚本会自动查找） |
| 目标板 | `promicro_uf2/nrf52840/stackedspi`（NICENANO / Adafruit UF2 引导） |

## 快速开始

1. 用 VSCode 打开 `SlimeVR-Tracker-nRF-CC.code-workspace`
2. `Ctrl+Shift+B` 运行 **「SlimeVR: 编译 Tracker (官方+补丁)」**
3. 产物：`build\latest.uf2`（另存一份带时间戳的 `SlimeVR-Tracker-nRF_<时间>.uf2` 和 `latest.hex`）
4. 运行 **「SlimeVR: 打开刷写工具」**（即 `..\SlimeVR-nRF-Tool\SlimeVRTool.exe`），
   在 GUI 里选择固件点「刷入所选固件」；它会自动通过串口发 `dfu` 让 Tracker 进 UF2 引导

命令行等价：

```powershell
powershell -File scripts\build-official.ps1            # 增量编译
powershell -File scripts\build-official.ps1 -Pristine  # 全量重编
powershell -File scripts\update-official.ps1           # 拉官方最新 + 打补丁 + 编译
..\SlimeVR-nRF-Tool\SlimeVRTool.exe --list                  # 列出串口设备
..\SlimeVR-nRF-Tool\SlimeVRTool.exe --port COM30 info        # 命令行发指令（详见 scripts\README-SlimeVRTool.md）
```

## 补丁集（patches/tracker）

| 补丁 | 作用 |
|---|---|
| `0001-windows-skip-compile-commands-symlink` | Windows 无开发者模式时跳过 clangd 符号链接（Zephyr 会强制打开 compile_commands，脚本传 OFF 无效） |
| `0002-lsm6dsv-ext-hub-transaction` | **sensor-hub 事务重写**：accel DRDY 触发、hub 页读状态、干净基线校验、NACK 判定、settle 时序 —— 这是磁力计能出数的根因修复 |
| `0003-mag-scan-retry` | EXT 磁力计冷启动补扫：10 次 × 100ms |
| `0004-external-3v3-regulator-enable` | **电池供电修复**：无 VBUS 时强驱 P0.13 使能外部 3V3 |
| `0005-dfu-immediate` | `dfu` 命令走最小同步入口（见 0011），电源线程卡死时也能进 UF2 |
| `0007-qmc6309-ext-timing` | 磁力计 DRDY 预算 5ms + `Data not ready` 日志限频 |
| `0010-watchdog-uf2-fallback` | 看门狗模块：独立心跳线程喂狗、启动令牌计数、连续 3 次不健康自动进 UF2 |
| `0011-power-dfu-and-wdt` | `power.c` 最小同步 DFU 入口；软复位/关机前 `watchdog_stop()`（nRF WDT 不被软复位清除，否则 UF2 窗口只有 8 秒） |

> 补丁按文件生成，同一文件的多处改动落在同一个补丁里。相对官方新增源码约 325 行（其中 179 行是独立看门狗模块）。

## 已知问题

- **QMC6309H 部分芯片 `NVM_LOAD_DONE=0`**：诊断日志会看到 `Data not ready: STAT(0x09)=0x08`，寄存器读写正常但芯片不出测量数据 → 芯片级故障，换片即可（固件已能识别并区分 6309/6309H）。
- 电池供电依赖外部 3V3 稳压器由 P0.13 使能；若你的板子不是这种接法，请自行调整 0004。

## 致谢与来源

- 基础代码：[SlimeVR/SlimeVR-Tracker-nRF](https://github.com/SlimeVR/SlimeVR-Tracker-nRF)（MIT）
- sensor-hub 事务与 QMC6309H 变种的思路参考：[jitingcn/SlimeVR-Tracker-nRF](https://github.com/jitingcn/SlimeVR-Tracker-nRF)（MIT）
- 寄存器级时序整理：见 `docs/fork-EXT规范.md`

## 许可证

MIT，见 `SlimeVR-Tracker-nRF/LICENSE-MIT`。
## 刷写（GUI 工具）

编译完成后，双击 `..\SlimeVR-nRF-Tool\SlimeVRTool.exe`：

- 顶部按 VID/PID 自动区分 **Tracker**（`1209:7692`）/ **Receiver**（`1209:7690`），串口列表每秒刷新
- 「设备命令」区提供常用指令按钮：`Info` / `包计数` / `四元数` / `自检` / `硬件诊断` / `引脚自检` / `重启` / `进入 DFU` 等
- 刷写流程自动完成：串口发 `dfu` → 等 `NICENANO` 盘出现 → 写入 → 等设备重启
- 串口被别的程序占用（`PermissionError(13)`）时，点连接按钮旁的 **「强制抢占」**
  会把该 COM 对应的设备在 PnP 层禁用再启用，强制打断占用者（需管理员，会自动提权）
- 也支持命令行模式：`SlimeVRTool.exe --list` / `--port COM30 pintest`，详见 `scripts\README-SlimeVRTool.md`

## 构建输出目录

west 需要一个完整的 CMake 构建树（缓存、目标文件、sysbuild 中间产物），这个树放在 build\.work\。
`build\` 根目录只放最终产物，方便直接拿去刷写：

`
build/
├─ latest.uf2                          最新编译的 Tracker 固件
├─ latest.hex                          对应 hex（调试/量产可用）
├─ SlimeVR-Tracker-nRF_YYYYMMDD-HHmm.uf2   带时间戳的历史版本
├─ build-info.txt                      board / 编译时间 / 官方提交号
└─ .work/                              west 构建树（不要手动清理，除非要全量重编）
`

..\SlimeVR-nRF-Tool\SlimeVRTool.exe 默认就刷 build\latest.uf2。
