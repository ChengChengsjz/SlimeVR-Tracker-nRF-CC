# console.c 串口/DFU 路径审计报告

审计对象：`SlimeVR-Tracker-nRF/src/console.c`（对照 `official_firmware/src/console.c` 与补丁 0005/0010/0011）。本轮只读，未改动源码。

## 1. 命令分发主循环（空闲时无后台工作）

- 线程入口 `console_thread()` 在 L526；启动阶段 L529–536 只做一次性初始化（`console_getline_init()`、排空日志 `k_msleep(100)`、打印 banner/help），之后进入 `while(1)`（L582）。
- 循环体第一句就是阻塞读：USB 走 `console_getline()`（L584），RTT 走 `rtt_console_getline()`（L586）。`console_getline()` 是 Zephyr console 的阻塞调用，内部等待 UART RX 中断喂 FIFO；无人敲命令时线程挂起在 FIFO 上，不占 CPU、不轮询、不产生任何定时/后台工作。`parse_args`/`strtolower`/命令匹配（L588–593）只在读回一整行之后才执行。
- 线程创建：USB 由 `console_thread_create()`（L103–108，L106 `k_thread_create`），RTT 由 `K_THREAD_DEFINE`（L38）。优先级 `CONSOLE_THREAD_PRIORITY = 6`（`thread_priority.h` L5，可抢占）。

**结论 1 成立**：空闲时 console 线程只是阻塞在 getline，无后台工作、无 CPU/时序占用。

## 2. dfu 分支与残留头文件

- `dfu` 分支在 L678–689。ADAFRUIT 路径（`#if ADAFRUIT_BOOTLOADER`，L681–684）只调用 `sys_dfu_uf2_magic_reset()`（L683），该函数定义在 `src/system/power.c` L327（写 `NRF_POWER->GPREGRET=0x57` + `watchdog_stop()` + `sys_reboot()`），console.c 内**无重复写寄存器**。NRF5 路径（L686）仅 `gpio_pin_configure(gpio_dev, 19, …)` 拉低 GPIO19，是与官方一致的独立 nRF5 引导入口，非重复写寄存器。
- **残留无头 include（隐患）**：L26 `#include <zephyr/sys/reboot.h>` 与 L27 `#include <hal/nrf_power.h>` 已无任何引用。grep 全文件 `NRF_POWER|nrf_power|sys_reboot|GPREGRET` 仅命中 L27 的 include 行本身；寄存器写入与 `sys_reboot` 已全部移入 power.c。这两行由 0005 补丁引入，现已失效。**纯编译期、零运行时影响**，不影响断连。

## 3. 周期性 / 中断上下文代码

- console.c 内无 `k_sleep` 循环（L530 为启动时一次性）、无 `k_timer`、无 workqueue、无 ISR。唯一 `while(1)` 是命令循环（L582）。
- 无 `watchdog_feed()` 调用、无 `LOG_DBG` 打点（已按要求删除，grep 确认）。看门狗心跳在 `system/watchdog.c` 的独立线程，不在本文件。

## 4. 结论

console 路径**大概率不是断连/丢包根因**，证据：

1. 空闲时线程阻塞在 getline，不产生任何后台活动、不占 CPU。
2. 优先级关系：ESB 线程为协作式 `-2`（`thread_priority.h` L8），console 为可抢占 `6`，console **根本抢占不到 ESB**；对 sensor loop（优先级 7）也仅在“有输入唤醒”时才可能短暂抢占，无人操作时不会发生。
3. 唯一可能影响 ESB/sensor 的代码（`ping`/`pair`/`clear`/`scan`/`calibrate` 等）全部是用户主动输入才触发，非自动运行。

**最小修复建议（本轮未改）**：删除 console.c L26、L27 两行无头 include（`<zephyr/sys/reboot.h>`、`<hal/nrf_power.h>`），纯清理，不改变行为。其余无需改动。
