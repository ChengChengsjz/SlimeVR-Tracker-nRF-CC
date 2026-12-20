# SlimeVR nRF 固件：nRF Connect 侧边栏 GUI 流程（截图版）

> **本文的唯一职责**：演示在 **nRF Connect for VS Code 侧边栏**里点按钮完成
> 「加构建配置 → 编译 → 烧录」的界面操作。
>
> 命令行的等效做法见 [编译与烧录指南.md](编译与烧录指南.md)；
> 工具链路径与环境见 [编译环境.md](编译环境.md)；
> 日常刷写建议直接用工具
> [SlimeVR-nRF-Tool](https://github.com/ChengChengsjz/SlimeVR-nRF-Tool)，
> 比这里的手动拖拽更省事。

> 全部截图来自 2026-12-05 的实际操作（当时是旧的工作区布局与 NCS v3.4.x 工具链；仅截图位置参考）。
> 当前仓库使用 **NCS v3.1.1**，板名、路径与产物以 [编译与烧录指南.md](编译与烧录指南.md) 和本文下方修订过的表格为准。

---

## 0. 前置

- VS Code 打开本仓库（`SlimeVR-Tracker-nRF-CC.code-workspace`）
- 左侧活动栏点 **nRF Connect** 图标（芯片图标，约在活动栏中间）
- 工具链已安装（`nrfutil toolchain-manager list` 查看；本项目用 **v3.1.1**）

---

## 1. 在 Applications 里找到固件工程

![应用列表](<screenshots/flow-01-应用列表.png>)

| 应用 | 对应 |
|---|---|
| `tracker-nrf` | Tracker 固件 |
| `tracker-nrf-receiver` | Dongle（接收器）固件 |

- 点应用名左侧 **箭头** 展开
- 选 **“+ Add build configuration”**
- 底部 **Build** 面板在还没有配置时显示 “Add Build Configuration” 按钮

---

## 2. 填写构建配置（关键：Board target）

![选择板子](<screenshots/flow-02-选择板子.png>)

| 字段 | 值 |
|---|---|
| ① SDK | `nRF Connect SDK v3.1.1` |
| ② Toolchain | `nRF Connect SDK Toolchain v3.1.1` |
| ③ **Board target** | **Tracker → `promicro_uf2/nrf52840/stackedspi`**<br>**Dongle → `promicro_uf2`**（其它 dongle 板型见接收器仓库 README） |

切换板子：点右侧下拉箭头 → **直接键盘粘贴板名**（剪贴板 `Ctrl+V` 可绕开中文输入法）→ 回车。
下拉列表按字母排序，用输入过滤比翻找快。

---

## 3. 开始编译

![开始编译](<screenshots/flow-03-开始编译.png>)

表单滚到最底部，点 **“Generate and Build”**。

- 窗口小的时候先点 **“Scroll for more”** 展开
- 点下去一次性完成：保存构建配置 + 立即编译

---

## 4. Dongle 编译结果

![Dongle 编译成功](<screenshots/flow-04-Dongle编译成功.png>)

成功判据：

```
[01:52:14] build --build-dir .../tracker-nrf-receiver/build ... --board holyiot_21017/nrf52840
[01:53:09] Success.
```

产物：

产物在你选的构建目录下的 `zephyr\zephyr.uf2`（本仓库脚本的产物是 `build\receiver.uf2`）。

---

## 5. Tracker 编译结果

![Tracker 编译成功](<screenshots/flow-05-Tracker编译成功.png>)

成功判据：

```
[01:58:15] build --build-dir ... --board promicro_uf2/nrf52840/stackedspi
[01:59:38] Success.
```

产物：

产物在你选的构建目录下的 `zephyr\zephyr.uf2`（本仓库脚本的产物是 `build\latest.uf2`）。

选中构建配置后，左下方 **Actions** 区会出现：

| 按钮 | 作用 | 前提 |
|---|---|---|
| Build | 增量编译 | — |
| **Flash** | 通过调试探针烧录 | **需要 J-Link**（DAP-Link 不支持） |
| Debug | 单步调试 | 同上 |
| nRF KConfig GUI | 图形化改 Kconfig | — |

---

## 6. 烧录 Tracker（UF2）

![烧录 UF2](<screenshots/flow-06-烧录UF2.png>)

1. Tracker 进入 UF2 引导 → 资源管理器出现 **NICENANO (F:)** 盘
2. 把 `build\latest.uf2` 复制进去
3. 设备自动重启，**盘符消失 = 刷写完成**

也可以用任务：`Tasks: Run Task` → **SlimeVR: 刷入 Tracker (UF2 → NICENANO)**。

---

## 7. 验证（串口）

刷完后设备会枚举成 `VID_1209:7692`，串口 115200 发 `info`：

```
SlimeVR-Tracker-nRF ...
Target: promicro_uf2/nrf52840/stackedspi
IMU: LSM6DSV          ← 关键：不能是 None
Fusion: VQF
```

---

## 8. 常见问题

| 现象 | 原因/处理 |
|---|---|
| `Generate and Build` 没反应 | 按钮在表单**最底部**，先点 Scroll for more 展开 |
| 下拉框里找不到板子 | 先把过滤切到 “All”，再粘贴板名 |
| 编译报 Zephyr 补丁失败 | `core.autocrlf` 必须为 false（本次已改） |
| `vqf.c` 找不到 | `git -C tracker-nrf submodule update --init --recursive` |
| Flash 按钮灰色/报错 | 需要 J-Link 探针；DAP-Link 用 cortex-debug + pyOCD 调试 |
| IMU 显示 None | 排查 SPI 频率 / 接线；见下方“本次实验” |