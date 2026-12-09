# 疑难板 ESB 配对失败根因分析

板子：COM38，序列号 `90061C16F79D04C4`，标准 nRF52840 + LSM6DSV + QMC6309。
症状：之前能连，后来连不上；SlimeVR/dongle 侧看到它"疯狂尝试给 dongle 加自己的 ID"。

## 结论（两层，缺一不可）

### 第一层：固件缺陷（所有板子都受影响）

`nrf/subsys/esb/esb.c` 的 **TX 彻底失败路径没有把包从 TX FIFO 移除**。

```c
// on_radio_disabled_tx_wait_for_ack()  L1437-1454
} else {
    if (retransmits_remaining-- == 0) {
        last_tx_attempts = esb_cfg.retransmit_count + 1;
        interrupt_flags |= INT_TX_FAILED_MSK;   // ← 只置失败标志
        esb_state = ESB_STATE_IDLE;             // ← 没有 tx_fifo_remove_last()
```

对比成功的三条路径，它们都会出队：

| 位置 | 场景 | 出队 |
|---|---|---|
| L1313 `on_radio_end_tx_noack` | TX 完成 | ✅ `tx_fifo_remove_last()` |
| L1330 `on_radio_disabled_tx_noack` | TX 不等待 ACK | ✅ |
| L1420 `on_radio_disabled_tx_wait_for_ack` 成功分支 | 收到 ACK | ✅ |
| **L1450 失败分支** | **重传耗尽、没收到 ACK** | ❌ **缺失** |

后果：**每次发送失败永久泄漏一个 FIFO 槽**。`CONFIG_ESB_TX_FIFO_SIZE`（=8）次之后：

```c
if (tx_fifo.count >= CONFIG_ESB_TX_FIFO_SIZE) {
    return -ENOMEM;      // -12，之后每次写入都失败
}
```

而 `esb_write_payload()` 的 -ENOMEM 会让配对函数直接 `return false`，状态被打回
`PAIRING_FIND_DONGLES`，2 秒后重来 —— 这就是"疯狂加 ID"的死循环。

修复只需一行（见 `patches/nrf/0001-esb-tx-failed-fifo-leak.patch`）：

```c
last_tx_attempts = esb_cfg.retransmit_count + 1;
tx_fifo_remove_last();          // ← 新增
interrupt_flags |= INT_TX_FAILED_MSK;
```

### 第二层：这块板的射频 ACK 接收坏了（硬件）

在排障固件里加了 ESB 事件埋点（`esbstat` 命令）后测得：

| 指标 | 数值 | 含义 |
|---|---|---|
| `tx_ok` | **0** | 从来没有一次发送成功（收不到 ACK） |
| `tx_fail` | 396 → 1171 | 每次发送都失败 |
| `rx` | 6 ~ 21 | 能收到 dongle 的广播包（RX 本身是活的） |
| `write_enomem` | 修好后恒为 **0** | FIFO 不再泄漏 |

同时 dongle 侧日志证明 **包确实发到了**：

```
esb_event: Device DEB02CBAE086 is already stored with id 0
esb_event: Added tracker DEB02CBAE086 with tracker id 0 (rssi -44)
```

6 秒内 32 条，正好对应 tracker 每 2 秒发 8 个。

**发得出去、收得到、dongle 也 ACK 了，但 tracker 永远收不到 ACK。**

> 注：`rx` 计数的增加来自 RX/广播模式（找 dongle 阶段）。TX 之后的 ACK 接收窗口
> 完全失效，所以这不是"接收机全坏"，而是**发送后的 ACK 接收通路**有问题。

## 验证过程

| 步骤 | 结果 |
|---|---|
| `clear` + `pair`（A 方案） | 无效（用户已先试过） |
| `reset_config all` + `reset_data all`（B 方案） | `NVS and retained reset`，**仍然无效** → 排除数据损坏 |
| `set 00005ac152eb4778 0`（手工配对，绕过握手） | `Tracker ID: 0`，状态 6↔7 反复，`tx_ok=0 tx_fail=457` |
| 给 ESB 加埋点（`esbstat`） | 定位到 TX 全部失败 + FIFO 泄漏 |
| 打上 FIFO 泄漏修复并重刷 | `write_enomem=0`，**`Write error: -12` 消失**，但 `tx_ok` 仍然 0 |

结论：**软件层面能修的只有那个 FIFO 泄漏；ACK 收不到是这块板的硬件问题。**

## 影响范围

- **这块板**：射频 ACK 接收通路故障 → 无法配对、无法使用，需返修/换板
- **其它板子**：只要出现偶发 ACK 丢失（干扰、距离），累计 8 次失败后就会永久卡死
  到重启为止 —— 这是**所有板子都存在的健壮性缺陷**，建议把补丁打进去

## 相关文件

| 文件 | 说明 |
|---|---|
| `patches/nrf/0001-esb-tx-failed-fifo-leak.patch` | NCS `nrf/subsys/esb/esb.c` 的一行修复（west 依赖，需单独应用） |
| `SlimeVR-Tracker-nRF/src/connection/esb.c` | 新增 ESB 事件埋点计数器 |
| `SlimeVR-Tracker-nRF/src/connection/pairing.c` | 写失败时打印 `attempts/enomem/ok_tx/fail_tx/rx` |
| `SlimeVR-Tracker-nRF/src/console.c` | 新增 `esbstat` / `esbstat reset` 命令 |

## 给后续排查的建议

1. 判断"能不能发出去"和"能不能收到 ACK"要分开测——本案例里两者完全相反
2. 不要用 `clear`/`reset_*` 之外的猜测去试，先量 `tx_ok`
3. `-ENOMEM` 在 ESB 里只有一个含义：TX FIFO 满；先怀疑泄漏，再怀疑射频
4. 排障固件的 `esbstat` 是通用工具，以后遇到"连不上"的板子先跑它

## 这个 bug 是上游 NCS 的，不是 SlimeVR / jitingcn 引入的

对比了三个 SDK 源码（2026-12-10 取 GitHub 原始文件）：

| SDK | 来源 | TX 失败分支是否出队 |
|---|---|---|
| **stock NCS v3.1.1** | `nrfconnect/sdk-nrf` | ❌ 无（L1447-1448 只置 `INT_TX_FAILED_MSK`；全文 3 处 `tx_fifo_remove_last()` 全在成功路径） |
| **SlimeVR/sdk-nrf v3.1-slimevr**（官方固件用） | `SlimeVR/sdk-nrf` | ❌ 无（L1449-1450，与 stock 3.1.1 完全一致） |
| **jitingcn/sdk-nrf v3.4-branch**（基于 NCS 3.4.0） | `jitingcn/sdk-nrf` | ❌ 无（L2002-2009 只 `atomic_set_bit(ESB_EVENT_TX_FAILED)`，没有 `tx_fifo_remove_first()`） |

结论：
- **官方固件有这个问题**（`official_firmware/west.yml` 里 pin 的是 `SlimeVR/sdk-nrf` 的 `v3.1-slimevr`）
- **jitingcn 的固件也有**（3.4 分支重写了实现，失败路径依然不出队）
- 根子在 **Nordic 上游 NCS**，不是哪家 fork 自己写坏的

3.4 分支的变化（不影响结论）：
- `tx_fifo.count` 改成 `atomic_t`，函数改名 `tx_fifo_remove_first()`
- 新增 `esb_flush_tx()`（L3269-3301）可以清空，但**失败时不会自动调用**
- `esb_write_payload()` 仍是 `count >= CONFIG_ESB_TX_FIFO_SIZE` 就返回 `-ENOMEM`（L2893）

因此给 jitingcn 的 3.4 分支打补丁时，要改成在 L2009 之前调用 `tx_fifo_remove_first()`。

## 上游反馈建议

1. 给 `nrfconnect/sdk-nrf` 提 issue：`subsys/esb` 在 TX 重传耗尽时不释放 TX FIFO 槽位
2. 给 `SlimeVR/sdk-nrf` 和 `jitingcn/sdk-nrf` 各提一个 PR，指向本文的补丁
3. 我们自己先在构建里带上 `patches/nrf/0001-esb-tx-failed-fifo-leak.patch`
