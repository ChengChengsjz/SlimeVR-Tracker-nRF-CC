# 第三方板：Daxiong NICE NANO（带 SoftDevice 布局）

## 为什么单独一篇

这块板与我们的 ProMicro nRF52840 + LSM6DSV + QMC6309 板**硬件同设计**，
但 **bootloader 布局不同**。直接刷我们的固件会写进错误地址，表现为
"刷写成功但板子不启动"，而且会覆盖掉它自带的 SoftDevice。

## 板子识别

插上后（进入 UF2 引导模式）：

```
USB CDC   : VID 0x239A  PID 0x00B3      （Adafruit nRF52 bootloader 系列）
U 盘       : 卷标 DXNICEBOOT

INFO_UF2.TXT:
  UF2 Bootloader fa0fd98-dirty
  Model: Daxiong NICE NANO
  Board-ID: Daxiong nRF52840
  Date: Jul 30 2026
  SoftDevice: S140 6.1.1          ← 关键差异
```

## 关键差异：应用基址

| 板子 | 应用基址 | 原因 |
|---|---|---|
| 本厂 NICENANO | `0x00001000` | 无 SoftDevice，MBR 之后直接放应用 |
| **Daxiong NICE NANO** | **`0x00026000`** | SoftDevice S140 6.1.1 占用 `0x1000..0x25FFF` |

固件里写死了目标地址，**不能用同一个文件两边通用**。

刷错的后果：

1. UF2 family 都是标准 `0xADA52840`，bootloader 会**接受并写入**（不报错）
2. 内容落到 `0x1000`，**覆盖 SoftDevice**
3. bootloader 跳转 `0x26000` 时那里是空的 → **不启动**

比"拒绝写入"更危险，所以工具层加了拦截（见下）。

## 编译

所有给这块板的固件产物都带 `-daxiong` 后缀：

```powershell
# 排障固件（假数据，先拿它验证硬件）
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-fake.ps1 -Daxiong
#   产物: build\fake-daxiong.uf2

# 正式固件
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-official.ps1 -Daxiong
#   产物: build\latest-daxiong.uf2 / latest-daxiong.hex
#         build\SlimeVR-Tracker-nRF_<时间戳>-daxiong.uf2
```

`-Daxiong` 做三件事：

1. 追加 overlay `prj_sd.conf` → `CONFIG_FLASH_LOAD_OFFSET=0x26000`
2. 使用独立构建目录（`.work-fake-daxiong` / `.work-daxiong`），不污染本厂板的产物
3. 产物文件名带 `-daxiong`

验证基址是否正确（工具的命令行也能查）：

```
fake.uf2          base = 0x00001000   family = 0xADA52840   本厂板
fake-daxiong.uf2  base = 0x00026000   family = 0xADA52840   Daxiong
```

## 刷写

**方式一：工具 GUI**

1. 双击复位键进入 UF2 引导（卷标 `DXNICEBOOT`）
2. 固件下拉框选 `fake-daxiong.uf2` / `latest-daxiong.uf2`
3. 点「刷入所选固件」

工具已能识别 `DXNICEBOOT` 这类非 `NICENANO` 的卷标（枚举所有盘，凡根目录
同时有 `INFO_UF2.TXT` 和 `INDEX.HTM` 就认作 UF2 盘）。

**方式二：直接拖盘**

把 `.uf2` 拖进 `DXNICEBOOT` 盘即可。

**防呆**：工具在写盘前会检查「固件基址 vs 目标盘 bootloader 布局」，
不匹配时直接拒绝并提示换用 `-daxiong` 那个文件：

```
拒绝刷写：固件布局与目标板不匹配。
目标板是 SoftDevice 布局（UF2 Bootloader fa0fd98-dirty / Model: Daxiong NICE NANO ...），
应用应从 0x26000 开始，而该固件基址是 0x1000。
请改用 -Daxiong 编译的固件（fake-daxiong.uf2 / latest-daxiong.uf2）。
```

## 刷上去之后要确认什么

刷 `fake-daxiong.uf2` 后连串口，依次跑：

```
info        → 应显示 SlimeVR-Tracker-nRF 0.1.3、IMU: LSM6DSV、Mag: QMC6309
diag        → LSM6DSV WHO_AM_I 应为 0x70；QMC6309 CHIP_ID 应为 0x90
pintest     → 8 根传感器引脚（MISO/MOSI/SCK/CS/INT/VCC/GND/CLK）全 OK
pkts        → t0 计数应持续增长（说明 Server 注册包在发）
```

- `pintest` 通过但 `diag` 读不到 ID → 传感器芯片问题，不是引脚
- `pintest` 有 FAIL → 该板引脚/焊接与本厂板不一致或已损坏

## 注意

- **两侧固件不可混用**。本厂板刷 `-daxiong` 版本同样会失败（基址 0x26000，本厂 bootloader 跳 0x1000）。
- 这块板自带 SoftDevice，但我们的固件**不使用**它（Zephyr 的 MPSL 是链接进应用的），
  SoftDevice 只是占了地址空间、决定了应用基址。
- 换了别的第三方 NICE!NANO 克隆，先读它的 `INFO_UF2.TXT`：
  - 有 `SoftDevice: ...` → 用 `-Daxiong` 流程（基址 0x26000）
  - 没有 → 用普通流程（基址 0x1000）
