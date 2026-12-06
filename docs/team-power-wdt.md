# 电源 / 看门狗分析报告（team-power-wdt）

> 范围：`src/system/`、`src/main.c`、`prj.conf`、`app.overlay`。本轮只读，未改任何源码。
> 注：写作时 `SlimeVR-Tracker-nRF` 树已被并发回退到 clean（无 watchdog.c/app.overlay）。分析依据 `patches/tracker/0010`、`0011` 及抓取到的补丁后源码，结论对应“补丁已应用”的固件。

## 1. WDT 用哪个时钟，会不会影响时基/休眠
- **用 LFCLK（32.768kHz），独立计数器**，与 RTC、RADIO 并行。证据：`nrfx_wdt.c:66` `ticks = reload_value*32768/1000`；`wdt_nrfx.c:126-127` 注释“given in 32768 Hz clock ticks”。
- **不改 HFCLK、不改 LFCLK 源、不动 RTC/ESB 时基**。本工程 LFCLK 源为 LFRC（`prj.conf:73`），`esb.c:563` `clock_init_external()` 开机切 LFXO——此切换在 WDT 1.5s 启动前完成，二者无交互。
- **不阻止深度休眠**：System OFF（`sys_poweroff`）下所有外设含 WDT 断电；`watchdog.c:100` 只设 `WDT_OPT_PAUSE_HALTED_BY_DBG`（未设 PAUSE_IN_SLEEP），RUN_SLEEP 仅让 WDT 在 WFI 空闲继续计数，不影响入眠。
- **隐患**：nRF52840 无 `TASKS_STOP`（`nrf52840.h:2052-2068`，WDT 结构体只有 TASKS_START）→ `NRF_WDT_HAS_STOP=0` → `wdt_nrfx.c:97-99` `wdt_nrf_disable()` 返回 `-EPERM` 什么也不做。故 `watchdog.c:116` 的 `watchdog_stop()` **实际停不掉 WDT**，只清 `wdt_ready`；软复位后 WDT 仍在跑。

## 2. 各线程优先级与心跳线程影响
`thread_priority.h`：ESB=-2（协作，`esb.c:49`）、console/power/led/usb=6、sensor_loop/scan=7、watchdog=14（`watchdog.c:152` 硬编码）。`NUM_PREEMPT_PRIORITIES=15`（`.config:92`），抢占优先级 0~14，idle=15。
**watchdog(14) 是最低抢占级，仅高于 idle**：不抢占 ESB（协作，不可抢占）、不抢占 sensor_loop(7)；每次醒来只写一次 RR 寄存器（`nrfy_wdt_reload_request_set`），亚微秒。1Hz 唤醒相对 power(10Hz)、ESB CONNECTED(~1kHz `k_msleep(1)`) 可忽略，**不会踩 ESB/sensor 时序**。

## 3. 8s/1s 会不会因 EXT 阻塞复位
**不会。** 心跳线程独立（14）、每 1s 喂，8s 超时余量 8×。sensor_loop(7) 的 EXT 阻塞是“挂起/等待”（sleep/pend，非忙等），期间 watchdog 线程照常运行喂狗，WDT 不触发。WDT 只在“调度器整体死锁”或“高优先级线程连续忙等 >8s”才复位。
→ **间歇断连+丢包不应来自 WDT 复位**；与 `team-esb-link`（TDMA 漂移/LFRC 精度）、`team-imu-timing`（EXT 事务 3~20ms 超 6ms 预算致错窗）的结论互洽。反言之：独立心跳使 WDT **无法发现“sensor 挂起”**，只防忙等/死锁，保护价值有限。

## 4. 本目录相对官方的全部改动（patch 0010/0011）
- `app.overlay`(新)：`&wdt0{status="okay";}`。
- `prj.conf`：`+CONFIG_WATCHDOG=y`（:146）。
- `src/main.c`：:28 include；:43-58 `dog_reset` 检测 + `watchdog_boot_check/mark_clean`。
- `src/system/watchdog.c/.h`(新)：心跳线程 + UF2 回退。
- `src/system/power.c`：:29 include；:326-333 `sys_dfu_uf2_magic_reset()`；:394、:437-438 `watchdog_stop/mark_clean`。`power.h`:+声明。
逐条评估：**运行时唯一持续活动是心跳喂狗**，其余是启动/关机/DFU 一次性路径，均不碰链路时序；唯一缺陷是 `watchdog_stop()` 无效。

## 5. 最小方案（保留看门狗、不影响链路）
1. **首选：加 Kconfig 开关默认关**。`prj.conf` 增 `CONFIG_SLIMENRF_WATCHDOG=n`；`Kconfig` 增 `bool` 默认 n；`watchdog.c` 顶层 `#if defined(CONFIG_SLIMENRF_WATCHDOG)` 包裹、`watchdog.h` 声明同步。默认关闭=回到未启用态，链路零影响。
2. **若要启用**：`watchdog.c:22-25` 调大 `WDT_TIMEOUT_MS 8000→16000`、`WDT_FEED_PERIOD_MS 1000→2000`（余量 8×→16×）；优先级 14 已最低，无需改。
3. **修 stop 语义**：nRF52840 停不掉 WDT，重启/DFU 前不能依赖 `wdt_disable()`，只能进 System OFF 掉电或让 bootloader 喂狗；至少改 `watchdog_stop()` 注释并显式返回 `-EPERM` 告警。
4. “喂狗挪到 ESB 空闲回调”属 `src/connection/`，超出本目录，需 lead 协调，本轮不动。
