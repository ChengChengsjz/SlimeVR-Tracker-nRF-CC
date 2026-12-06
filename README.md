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
4. 让 Tracker 进入 UF2 引导（串口发 `dfu` / 双击复位），运行 **「SlimeVR: 刷入 Tracker (UF2)」**

命令行等价：

```powershell
powershell -File scripts\build-official.ps1            # 增量编译
powershell -File scripts\build-official.ps1 -Pristine  # 全量重编
powershell -File scripts\update-official.ps1           # 拉官方最新 + 打补丁 + 编译
powershell -File scripts\flash-tracker-uf2.ps1         # 刷入 NICENANO 盘
```

## 补丁集（patches/tracker）

| 补丁 | 作用 |
|---|---|
| `0001-windows-skip-compile-commands-symlink` | Windows 无开发者模式时跳过 clangd 符号链接，避免 CMake 失败 |
| `0002-lsm6dsv-ext-hub-and-prefetch` | **LSM6DSV sensor-hub 事务重写**：加速度计 DRDY 触发、hub 页读状态、干净基线校验、settle 时序；并把磁力计数据读改为**连续预取**（hub 常驻，采样时只读输出寄存器，双读比对 + 失败回退） |
| `0003-mag-scan-retry-and-variant` | 磁力计冷启动补扫（6×50ms + 最多 3 次延时补扫）；按地址判定 QMC6309H；传感器线程喂看门狗 |
| `0004-external-3v3-regulator-enable` | **电池供电修复**：无 VBUS（电池）时强驱动 P0.13 使能外部 3V3 稳压器，插 USB 时保持原下拉 |
| `0005-dfu-immediate` | `dfu` 命令直接写 `GPREGRET=0x57` 并重启，绕过可能卡死的电源线程 |
| `0006-mag-scan-qmc6309-at-0x0c` | 扫描表新增 0x0C 地址组（该模块的 QMC6309H 在 0x0C，官方表只有 0x7C） |
| `0007-qmc6309-ext-timing` | 磁力计 DRDY 超时 2ms→10ms、`Data not ready` 日志限频、初始化软复位 |
| `0009-qmc6309h-variant` | QMC6309H 变种：不支持 1Hz/10Hz 档，自动改用 50Hz |
| `0010-watchdog-uf2-fallback` | **看门狗 + UF2 兜底**：连续 3 次看门狗复位后自动写 `GPREGRET=0x57` 重启进 UF2 引导，避免"卡死必须人肉复位" |

> 补丁按文件生成，同一个文件的多处改动会落在同一个补丁里（例如 0003 同时含扫描补扫与看门狗喂狗）。

## 已知问题

- **QMC6309H 部分芯片 `NVM_LOAD_DONE=0`**：诊断日志会看到 `Data not ready: STAT(0x09)=0x08`，寄存器读写正常但芯片不出测量数据 → 芯片级故障，换片即可（固件已能识别并区分 6309/6309H）。
- 电池供电依赖外部 3V3 稳压器由 P0.13 使能；若你的板子不是这种接法，请自行调整 0004。

## 致谢与来源

- 基础代码：[SlimeVR/SlimeVR-Tracker-nRF](https://github.com/SlimeVR/SlimeVR-Tracker-nRF)（MIT）
- sensor-hub 事务与 QMC6309H 变种的思路参考：[jitingcn/SlimeVR-Tracker-nRF](https://github.com/jitingcn/SlimeVR-Tracker-nRF)（MIT）
- 寄存器级时序整理：见 `docs/fork-EXT规范.md`

## 许可证

MIT，见 `SlimeVR-Tracker-nRF/LICENSE-MIT`。
## 快速刷写（交互式菜单）

编译完成后，双击 scripts\flash-menu.cmd（或 !Firmware\tools\flash-menu.cmd）：

`
1) 刷入最新编译固件（自动进 UF2 并写入）
2) 从列表选择固件刷入（也可直接把 .uf2 拖进窗口）
3) 只进入 UF2 引导 / 查看当前状态
4) 退出
`

它会自动找到 uild 下最新的 zephyr.uf2，必要时通过串口发 dfu 让 Tracker 进入 UF2 引导，
再写入 NICENANO 盘并等待重启，适合连续刷多块板。
## 构建输出目录

west 需要一个完整的 CMake 构建树（缓存、目标文件、sysbuild 中间产物），这个树放在 build\.work\。
build\ 根目录只放最终产物，方便直接拿去刷写：

`
build/
├─ latest.uf2                          最新编译的 Tracker 固件
├─ latest.hex                          对应 hex（调试/量产可用）
├─ SlimeVR-Tracker-nRF_YYYYMMDD-HHmm.uf2   带时间戳的历史版本
├─ build-info.txt                      board / 编译时间 / 官方提交号
└─ .work/                              west 构建树（不要手动清理，除非要全量重编）
`

scripts\flash-menu.cmd 默认就刷 build\latest.uf2。
