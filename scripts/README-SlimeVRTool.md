# SlimeVR Tracker / Receiver Tool

源码: `scripts\slimevr_tool.py`；打包脚本: `scripts\build-exe.ps1`。

一个窗口里搞定 Tracker 与 Receiver 的刷写、连接和调试命令，替代原来的
`flash-menu.ps1` / `serial-monitor.ps1` 交互式菜单。

## 直接用

双击（或从 VSCode 任务运行）：

```
scripts\SlimeVRTool.exe
```

`scripts\flash-menu.cmd` 也已改成优先启动这个 exe；找不到 exe 时才回退到旧的
PowerShell 菜单。

## 功能

**设备识别**

- 右上角按 VID/PID 自动区分：`Tracker = 0x1209:0x7692`，`Receiver = 0x1209:0x7690`
- 可选择只看 Tracker / 只看 Receiver / 全部
- **串口列表每秒自动刷新**：插拔设备立即更新；已选端口被拔掉会自动断开并清空，
  不会再沿用上一次的 COM 号
- 顶部显示“已发现: Tracker n / Receiver m”，类型选错时会在控制台提示

**固件刷写（UF2）**

- 固件下拉框自动列出 `build\*.uf2`（`fake.uf2` 排最前，其次 `latest.uf2`）
- 支持浏览任意 `.uf2`
- 一键流程：串口发 `dfu` → 等 `NICENANO` 盘出现 → 写入 → 等设备重启
- 也可只“进入 DFU”不刷写（手动双击复位键同样可以）
- 直接调用 `scripts\build-official.ps1` / `build-fake.ps1` 编译，输出实时打到控制台

**串口控制台**

- 实时收发，自动去掉 ANSI 颜色码
- 命令历史（↑/↓）、清屏、保存日志

**命令按钮**

| Tracker | Receiver |
|---|---|
| Info / 包计数 / 四元数 / Uptime | Info / 已配对列表 / Uptime |
| 自检 / 硬件诊断 / 引脚自检 | 重启 / 进入 DFU / 清空配对 |
| 进入配对 / 重启 / 进入 DFU | 手动 `add <12位小写十六进制>` |

> `pkts` 会打印 8 类传输包的发送计数和 `server_protocol`；
> `quat` 打印当前融合四元数。这两个命令是排障固件验证的关键手段。

> `pintest` 做传感器引脚完整性自检：对 `P0.11 MISO / P0.24 MOSI / P0.22 SCK /
> P1.00 CS / P0.02 INT` 逐根做「驱动回读 + 上拉下拉 + 两两短路」检测，
> 用于在 IMU 焊上去之前判断 nRF52840 的引脚本体是否完好。
> **注意**：测试会把引脚当普通 GPIO 用，跑完要点一次「重启」恢复 SPI。
> 结果在 IMU 未焊接时最准确；已焊时芯片的 ESD 二极管会负载焊盘，需要结合芯片在不在解释。

## 从源码构建 exe

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-exe.ps1
```

产物：`scripts\SlimeVRTool.exe`（单文件，约 11 MB，无需安装 Python）。

依赖：Python 3.12 + `pyserial` + `pyinstaller`

```powershell
<python> -m pip install pyserial pyinstaller
```

## 直接跑（不打包）

```powershell
<python> scripts\slimevr_tool.py
```

在源码目录里跑时，工作区根目录由脚本位置自动推断（寻找包含 `SlimeVR-Tracker-nRF`
的上级目录），也可以用 exe 放在 `scripts\` 下，同样能定位到工作区。
