# 疑难板 ESB 配对失败根因分析

板子：COM38，序列号 `90061C16F79D04C4`，标准 nRF52840 + LSM6DSV + QMC6309。
症状：之前能连，后来连不上；SlimeVR/dongle 侧看到它"疯狂尝试给 dongle 加自己的 ID"。

## 结论

### 根因：这块板的射频 ACK 接收通路坏了（硬件）

排障固件里加了 ESB 事件埋点（`esbstat` 命令）后测得：

| 指标 | 数值 | 含义 |
|---|---|---|
| `tx_ok` | **0** | 从来没有一次发送成功（收不到 ACK） |
| `tx_fail` | 396 → 1171 | 每次发送都失败 |
| `rx` | 6 ~ 21 | 能收到 dongle 的广播包（RX 本身是活的） |

同时 dongle 侧日志证明 **包确实发到了**：

```
esb_event: Device DEB02CBAE086 is already stored with id 0
esb_event: Added tracker DEB02CBAE086 with tracker id 0 (rssi -44)
```

6 秒内 32 条，正好对应 tracker 每 2 秒发 8 个。

**发得出去、dongle 收得到、也 ACK 了，但 tracker 一次 ACK 都收不到。**

`rx` 计数的增加来自 RX/广播模式（找 dongle 阶段）。TX 之后的 ACK 接收窗口完全失效，
所以不是"接收机全坏"，而是**发送后的 ACK 接收通路**有问题 → 需返修/换板。

### 附带发现：NCS 的 ESB 在 TX 失败时泄漏 FIFO 槽位（不修改）

`nrf/subsys/esb/esb.c` 里，TX 彻底失败的分支只置失败标志，不把包从 TX FIFO 移除：

```c
// on_radio_disabled_tx_wait_for_ack()
} else {
    if (retransmits_remaining-- == 0) {
        last_tx_attempts = esb_cfg.retransmit_count + 1;
        interrupt_flags |= INT_TX_FAILED_MSK;   // ← 没有 tx_fifo_remove_last()
        esb_state = ESB_STATE_IDLE;
```

三条成功路径都会出队（L1313 / L1330 / L1420），只有失败路径漏了。后果是每次失败
泄漏一个槽位，`CONFIG_ESB_TX_FIFO_SIZE`（=8）次后 `esb_write_payload()` 永久返回
`-ENOMEM`；而配对函数遇到负返回值直接 `return false`，状态被打回"找 dongle"，
2 秒后重来 —— 这就是"疯狂加 ID"的死循环。

**该问题属于上游 Nordic NCS，不是 SlimeVR 或 jitingcn 引入的**（2026-12-10 取原始文件对比）：

| SDK | 来源 | TX 失败分支是否出队 |
|---|---|---|
| stock NCS v3.1.1 | `nrfconnect/sdk-nrf` | ❌ 无（3 处出队全在成功路径） |
| SlimeVR/sdk-nrf `v3.1-slimevr`（官方固件 pin 的版本） | `SlimeVR/sdk-nrf` | ❌ 无，与 stock 3.1.1 一致 |
| jitingcn/sdk-nrf `v3.4-branch`（NCS 3.4.0） | `jitingcn/sdk-nrf` | ❌ 无（只 `atomic_set_bit(ESB_EVENT_TX_FAILED)`） |

**决策：不修改。** 官方固件和 jitingcn 都没有改这一处，我们保持一致，`nrf/` 目录保持
上游原样（`git status` 干净）。本文件只作为分析记录；以后 Nordic 上游修了，再跟版本走。

## 验证过程

| 步骤 | 结果 |
|---|---|
| `clear` + `pair` | 无效 |
| `reset_config all` + `reset_data all` | `NVS and retained reset`，**仍然无效** → 排除数据损坏 |
| `set 00005ac152eb4778 0`（手工配对，绕过握手） | `Tracker ID: 0`，状态 6↔7 反复，`tx_ok=0 tx_fail=457` |
| 给 ESB 加埋点（`esbstat`） | 确认 TX 全部失败（收不到 ACK），同时暴露 FIFO 泄漏 |
| 临时试打 FIFO 泄漏修复并重刷 | `-ENOMEM` 消失、`write_enomem=0`，但 `tx_ok` 仍为 0 → 证明硬件才是根因（**该改动已按要求撤销**） |

## 影响范围

- **这块板**：射频 ACK 接收通路故障 → 无法配对、无法使用，需返修/换板（IMU 与磁力计本身是好的）
- **其它板子**：偶发 ACK 丢失（干扰、距离）累计 8 次后理论上会卡到下次 `esb_initialize`；
  实际情况是官方与 jitingcn 都未处理，按现有策略不做改动，遇到时**重启即可恢复**

## 相关文件

| 文件 | 说明 |
|---|---|
| `SlimeVR-Tracker-nRF/src/connection/esb.c` | ESB 事件埋点计数器（诊断用，保留） |
| `SlimeVR-Tracker-nRF/src/connection/pairing.c` | 写失败时打印 `attempts/enomem/ok_tx/fail_tx/rx` |
| `SlimeVR-Tracker-nRF/src/console.c` | `esbstat` / `esbstat reset` 命令 |

## 给后续排查的建议

1. 判断"能不能发出去"和"能不能收到 ACK"要分开测——本案例里两者完全相反
2. 遇到"连不上"先跑 `esbstat` 看 `tx_ok`，能立刻区分"发不出去"和"收不到 ACK"
3. `-ENOMEM` 在 ESB 里只有一个含义：TX FIFO 满
4. 看到反复的 `Write error: -12`，先怀疑这块板收不到 ACK，而不是配对逻辑有问题
