# SlimeVR Tracker / Receiver Tool

源码: `scripts\slimevr_tool.py`；打包脚本: `scripts\build-exe.ps1`。

一个窗口里搞定 Tracker 与 Receiver 的刷写、连接和调试命令。
所有设备相关操作都集中在这个 exe 里，不再使用独立的 PowerShell 菜单/串口脚本。

## 直接用

双击（或从 VSCode 任务运行）：

```
scripts\SlimeVRTool.exe
```

除此之外没有其它设备操作脚本；需要自动化时用命令行模式（见下）。

## 功能

**设备识别**

- 右上角按 VID/PID 自动区分：`Tracker = 0x1209:0x7692`，`Receiver = 0x1209:0x7690`
- 可选择只看 Tracker / 只看 Receiver / 全部
- **串口列表每秒自动刷新**：插拔设备立即更新；已选端口被拔掉会自动断开并清空，
  不会再沿用上一次的 COM 号
- 顶部显示“已发现: Tracker n / Receiver m”，类型选错时会在控制台提示

**固件刷写（UF2）**

- 自动识别任意 UF2 引导盘（NICENANO / DXNICEBOOT 等），不靠固定卷标
- 写盘前检查固件基址与板子 bootloader 布局是否匹配，不匹配直接拒绝（防止第三方板刷错变砖）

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

> **强制抢占**：串口被别的程序占着（`PermissionError(13)` / 拒绝访问）时，
> 点连接按钮旁边的「强制抢占」，工具会把该 COM 对应的串口设备在 PnP 层
> **禁用再启用**，强制打断所有占用者。这一步需要管理员权限，非管理员
> 运行时会自动请求 UAC 提权。

> `pintest` 做传感器引脚完整性自检：对 `P0.11 MISO / P0.24 MOSI / P0.22 SCK /
> P1.00 CS / P0.02 INT` 逐根做「驱动回读 + 上拉下拉 + 两两短路」检测，
> 用于在 IMU 焊上去之前判断 nRF52840 的引脚本体是否完好。
> **注意**：测试会把引脚当普通 GPIO 用，跑完要点一次「重启」恢复 SPI。
> 结果在 IMU 未焊接时最准确；已焊时芯片的 ESD 二极管会负载焊盘，需要结合芯片在不在解释。


## 命令行模式

同一个 exe 也支持无界面调用，适合自动化/脚本化验证：

```powershell
SlimeVRTool.exe --list                     # 列出串口（带 tracker / receiver 分类）
SlimeVRTool.exe --port COM30 info          # 发一条命令并打印输出
SlimeVRTool.exe --port COM30 pintest --seconds 8
SlimeVRTool.exe --port COM30 "info;pkts"   # 多条命令用 ; 分隔
```

| 参数 | 说明 |
|---|---|
| `--list` | 列出串口，格式 `端口 类型 描述 序列号` |
| `--port <COMx>` | 目标串口 |
| `--seconds <n>` | 每条命令发送后收集输出的秒数（默认 5） |
| `--raw` | 保留 ANSI 颜色码 |
| `--takeover-port <COMx>` | 强制释放该 COM 的占用（禁用/启用设备，需管理员） |
| `--flash <uf2> [--port COMx]` | 无界面刷写：进 DFU → 写盘 → 等设备重新枚举 |

不带参数时启动图形界面。exe 以**控制台模式**打包，GUI 启动时会自动隐藏
自带控制台窗口，所以图形界面看不出区别，而命令行模式的 stdout 正常可用
（可直接重定向到文件）。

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
