# ESB 数据阶段掉线分析（team-esb-link-2）

> 范围：`src/connection/`。本轮只读，未改代码；最小改法在文末。

## 1. TDMA 时基/窗口在哪建立

- **时基（timer_offset）唯一同步点**：`found_dongle()`(esb.c:91-102) 里 `tdma_update_timer_offset(diff)`(esb.c:97)，`diff = received_time - time`。`received_time` 是 dongle 信标携带的 dongle 计数器（receiver esb.c:697-698 `tdma_get_timer()` 塞进 data[10..13]），`time = tdma_get_time()`（tracker tdma.c:36-38 `= (k_cycle_get_32()+timer_offset)&0x7FFF`）。即把 tracker 的 32.768kHz 计数器对齐到 dongle 计数器。
- **窗口 `our_window`：连接阶段不建立**。启动时取 `retained->tdma_window`（esb.c:576 `tdma_set_our_window`），此后只被 WINDOW_INFO 更新（esb.c:213）。**CONNECT_REPLY(202) 不含窗口号也不含时基**（receiver esb.c:187-208，ACK 载荷 11 字节无 timer/window 字段）；dongle 分配的窗口（receiver tdma.c:63-80 `tdma_get_or_allocate_tracker_window`）不回传给 tracker。
- **连上后数据按 `our_window` 发送**：`esb_write_current()` 在 esb.c:434 `while(!esb_skip_tdma && !tdma_is_our_window())` 门控，`tdma_is_our_window()`（tracker tdma.c:92-103）只在 `slot == 4+our_window`（每 ~14ms 一次）放行。

## 2. 为什么数据 TX 立刻大量失败

主因是**时基偏移 + 陈旧窗口号**，辅以**多 tracker 碰撞**，不是窗口分配逻辑错误：

- 连上后 tracker 手里只有 found_dongle 的**一次性** offset + 陈旧的 retained 窗口；两者在连接阶段（本补丁最长 3s）被 LFRC 漂移继续拉偏，而连接阶段无任何再同步。
- dongle 只在 slot 4-13 开 RX（receiver esb.c:851 `esb_initialize(false,false)`），slot 0-3 在发信标（TX，receiver esb.c:831-859）。tracker 的包一旦落到 slot 0-3 → 无 ACK → `tx_errors++`（esb.c:117-122）。
- LFRC 未校准（prj.conf:74 `CONFIG_CLOCK_CONTROL_NRF_K32SRC_RC_CALIBRATION=n`，±250~500ppm）。且 dongle 网络已有 Tracker 2/5 漂移（`missed it's window`），它们可闯入新 tracker 的窗口造成碰撞。
- 窗口**分配**本身无错（每 tracker 唯一窗口）；错在"发送时刻"偏移。

## 3. TX_ERROR_THRESHOLD

- **=100**，定义 esb.c:41（另有 `TX_ERROR_MAX=100` esb.c:42、`TX_ERROR_CLEAR_RATE=10` esb.c:43）。机制：TX_SUCCESS 时 `tx_errors -= 10`（esb.c:111-114）、TX_FAILED 时 `+1`（esb.c:119-120），即**成功率跌破 ~10% 才触发**。
- 0.2~0.4s 就 8→10，说明进入 CONNECTED 时 `tx_errors` 已接近 100（连接阶段累积的失败被带入），或数据阶段近乎 0% 成功。
- 只提高阈值：若数据包能偶尔 ACK（落 slot 4-13），提高阈值+清零能争取到 WINDOW_INFO 重同步窗口，**有效**；若包始终落 slot 0-3（永远无 ACK），仅提高阈值只会把踢出推迟 ~1.4s（73 包/s × 100），**不根治**。

## 4. 连接后重同步机制

- **有**：`ESB_PACKET_CONTROL_WINDOW_INFO(235)`。dongle 在**每次数据 ACK** 里附带（receiver esb.c:249-255），tracker 在 esb.c:209-224 更新 `our_window`（:213）与 `timer_offset`（:221，NTP 式平均）。
- 但它是**鸡生蛋**：重同步需要首个数据包先被 ACK；若首个包落 slot 0-3 被丢弃，就永远拿不到 WINDOW_INFO，直到 tx_errors 到阈值被踢。这就是数据阶段掉线的关键根因之一。

## 5. 最小改法（只改 `src/connection/esb.c`）

**1) 进入 CONNECTED 清零 `tx_errors`（必做，1 行）**，让连接阶段的失败计数不污染数据阶段预算：

```c
void esb_set_tracker_state(enum esb_tracker_state state) {
	enum esb_tracker_state old_state = esb_tracker_state;
	esb_tracker_state_last_change = k_uptime_get_32();
	esb_tracker_state = state;
	if(state == CONNECTED)
		tx_errors = 0; // 新链路：不继承连接阶段的失败计数
	LOG_INF("ESB state change: %d -> %d", old_state, state);
}
```

**2) 连接后宽限到首个 WINDOW_INFO 再恢复 TDMA 门控（推荐，更稳）**：`connect_to_dongle()` 成功进入 CONNECTED 时**先不置** `esb_skip_tdma=false`（esb.c:546），改在 event_handler 的 WINDOW_INFO 分支（esb.c:209-224）收到首个同步后再置 false。保证首个数据包有机会落到 slot 4-13 触发重同步。代价：连接后头几包以 ~15ms 间隔连发（需维持间隔避免半双工冲突），短窗内可能轻微撞其它 tracker。

## 6. 真正的根因（供 lead 决策，超出本 Agent 范围）

LFRC 未校准是系统性漂移源。建议由负责 prj.conf/system 的同事评估开启 `CONFIG_CLOCK_CONTROL_NRF_K32SRC_RC_CALIBRATION=y`（用 HFXO 定时校准 LFRC，漂移从 ±500ppm 降到 ~±20ppm），并配校准定时器。这能同时解释 Tracker 2/5 的 `missed it's window`。
