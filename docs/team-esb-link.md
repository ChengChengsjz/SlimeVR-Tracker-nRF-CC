# ESB 链路分析报告（team-esb-link）

> 范围：`src/connection/`。本轮只读，未改任何源码；补丁写在文末（未应用）。

## 1. 6↔7 转换逻辑（行号为 `src/connection/esb.c`）

- **6→7（FIND_DONGLE→DONGLE_CONNECT）**：`find_dongle()`（:502）以 RX+advertise 模式监听广播信道 22。收到配对的 dongle 状态信标 `ESB_PACKET_CONTROL_DONGLE_STATUS(233)` 时，`event_handler` :167-183 判 `pairing_get_paired_dongle()==dongle_hwid` 后调 `found_dongle()`（:91-102），其中 `tdma_update_timer_offset()` 同步时基并 `esb_set_tracker_state(DONGLE_CONNECT)`（:101）。
- **7 状态发什么**：`connect_to_dongle()`（:530-544）切到 TX 模式（`esb_initialize(true,false)`），循环内 `populate_connect_payload()`（:518-528）构造 `ESB_PACKET_DONGLE_CONNECT(201)`，走 pipe 1（配对地址）、`noack=false`、长度 24、CRC16，`esb_write_current()` 发送后 `k_msleep(15)`。
- **等什么应答**：`ESB_PACKET_DONGLE_CONNECT_REPLY(202)`，见 :187-205；`tracker_id<200` → `CONNECTED`（:194）。
- **超时/回退**：`connect_to_dongle()` 循环 `start+1000 > k_uptime_get()`（:537），1 秒内未收到 reply 则仍处 DONGLE_CONNECT → `esb_set_tracker_state(FIND_DONGLE)`（:542-543）。这正是日志里“每 1 秒 7→6”的来源。

## 2. 失败定性：对端不回 ACK（时序问题），非 CRC/长度问题

- **格式无问题**：第 3 节证明 `esb.c` 与官方逐字节一致；CRC=`ESB_CRC_16BIT`（:309）、重传 `retransmit_count=1`（:315）、载荷长度 24、地址派生均未变。dongle 对其它 tracker 正常，排除接收端。tracker 的 RX 方向也正常（每周期都收到信标，rssi 83-87）。
- **关键在于发送时机受时基约束**：`esb_write_current()`（:431-454）在 :434 `while(!esb_skip_tdma && !tdma_is_our_window())` 自旋，即 CONNECT 包只能在 tracker 自己的 TDMA 窗内发出。时基来自 `tdma_get_time_with_static_offset()` = `k_cycle_get_32()+timer_offset`（`tdma.c` :40-42、:36-38），即 **LFCLK 驱动的 32.768kHz RTC**（`tdma.h` :39-41 用 `#assert` 锁死 `CONFIG_SYS_CLOCK_HW_CYCLES_PER_SEC==32768`）。
- **时基是否被改动影响**：`prj.conf:73` 为 `CONFIG_CLOCK_CONTROL_NRF_K32SRC_RC=y`（内部 RC LFRC，且 :74 校准关闭，精度仅 ±250~500ppm），**该配置与官方一致、本轮补丁未改**。补丁只新增 `CONFIG_WATCHDOG=y`、3V3 使能、传感器时序、DFU/看门狗，均不触及 LFCLK/时基。
- **结论**：连接请求“发出时机”由 LFRC/RTC 决定。dongle 只在 tracker 窗（slot 4-13）处于 RX，slot 0-3 在发信标（receiver `esb.c` :831-852）。若本板 LFRC 偏差大，CONNECT 落入 dongle 的发送窗或错窗 → 无 ACK → 1s 超时回退。间歇断连+丢包正是 TDMA 漂移的典型特征，根因偏硬件（本板 RC 振荡器/RF 前端），非连接层软件回归。
- **定方向判据**：抓 dongle 串口。若从不打印 `Connect packet received from C4603E480EE7`（receiver :209），说明 tracker 的 CONNECT 根本没到（tracker 侧 TX/时序问题）；若打印了但 tracker 仍 7→6，说明 ACK 回程丢失。

## 3. src/connection 是否被改

**未改。** `git status` 改动清单里没有 `src/connection/`；对 tracker 与 `official_firmware` 全部 10 个文件做 SHA-256 比对，全部 `IDENTICAL`（esb.c/esb.h/tdma.c/tdma.h/pairing.c/pairing.h/connection.c/connection.h/nettests.c/nettests.h）。补丁集 `patches/tracker/*.patch` 也无一是 connection 相关。

## 4. Device status 152 / 154

`console.c:171` 打印 `get_status(SYS_STATUS_ALL)`，即 `status_state` 位域（`status.h:4-18`）：

- **152 = 128+16+8** = `SERIAL_ACTIVE`(串口已连) + `PLUGGED`(充电) + `USB_CONNECTED`(USB 已连)。无错误。
- **154 = 152 + 2** = 上述 + `CONNECTION_ERROR`(连接错误)。

两者都**没有** `SENSOR_ERROR`(1)。`CONNECTION_ERROR` 只在 `CONNECTION_ERROR`/`PAIRING_ERROR` 状态或 `esb_initialize` 失败时置位（`status.c:30`），且**只在 CONNECTED 状态被清除**（esb.c:673-676）。因此一旦早期某次搜索超时置位后，tracker 卡在 6↔7 永远到不了 CONNECTED，该位会一直保持 → 显示 154。

## 5. 串口定量统计关键字

tracker 侧：
- 断连/失败握手次数：`ESB state change: 7 -> 6`（每次=1 次连接失败）；`ESB state change: 8 ->` 为已连接后掉线。
- 搜索超时（30s 全失败）：`Couldn't find our dongle`（esb.c:645）。
- 丢包：`Dongle response packet number missmatch`（esb.c:155）；状态包字段 `data[10] packets_failed`（`fill_packets_stat` esb.c:272-281）经 `info`/状态包上报。
- 成功连接标志：`Connect reply from dongle:`（esb.c:190）。

dongle 侧（关键判别方向）：
- `Connect packet received from C4603E480EE7`（receiver :209）——CONNECT 是否到达。
- `Tracker %d missed it's window (expected %d, got %d)`（receiver :268）/ `broadcased in dongle's slot`（:265）——**TDMA 错窗，时钟漂移的直接证据**。
- `Tracker %d lost %d packets in a row`（receiver :293）。

## 6. 最小补丁（仅改 `src/connection/esb.c`，未应用）

根因是 CONNECT 阶段被 `tdma_is_our_window()` 卡在单一（可能错位/过期）窗口。dongle 在 slot 4-13 任意窗都接受 CONNECT，故连接阶段应取消 TDMA 门控、连续发送，提高命中率：

```c
// esb.c connect_to_dongle() (:530)
void connect_to_dongle() {
	clocks_allow_stopping(false);
	clocks_start();
	if(esb_initialize(true, false) != 0)
		return;
	esb_skip_tdma = true;              // 新增：连接阶段不依赖 TDMA 窗口
	uint64_t start = k_uptime_get();
	while(esb_get_tracker_state() == DONGLE_CONNECT && start + 3000 > k_uptime_get()) { // 1000→3000
		populate_connect_payload();
		esb_write_current();
		k_msleep(15);
	}
	esb_skip_tdma = false;             // 新增：连上后恢复 TDMA
	if(esb_get_tracker_state() == DONGLE_CONNECT)
		esb_set_tracker_state(FIND_DONGLE);
}
```

`esb_skip_tdma` 为 `esb.c:75` 既有静态量，仅在 :434 与 BTF_DUT(:590) 使用，切换安全。此补丁是“容忍时序漂移”的加固；若仍失败，需查本板 LFRC/RF 硬件。
