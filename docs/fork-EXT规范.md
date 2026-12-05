# LSM6DSV Sensor Hub（EXT / I2C-Master）寄存器级事务规范
**以社区 fork 语义为准，可直接照着改写官方 `LSM6DSV.c`**

- 分析对象
  - fork 参考：`!Firmware\src\tracker-nrf\src\sensor\imu\LSM6DSV.c`（下列 "F:" 行号均指此文件）
  - 官方待改：`!Firmware\official\SlimeVR-Tracker-NRF\src\sensor\imu\LSM6DSV.c`（"O:" 行号）
  - 接口层：两侧 `src\sensor\interface.c`、`src\sensor\interface.h`（`sensor_ext_ssi_t`）
  - 调用方：`src\sensor\mag\QMC6309.c`、`src\sensor\sensor.c`、`src\sensor\sensors.h`
  - 已打补丁：`docs\patches\tracker\0002`（ext 等待条件）、`0003`（扫描重试）、`0006`（0x0C 重复条目）、`0007`（mag 超时）
- 数据手册依据：LSM6DSV DS13476 Rev2 第 17 章（sensor hub 寄存器）、AN5922

---

## 0. 一句话结论

fork 的 EXT 事务是**"一条确定性的单 epoch 时序"**：先让 master 静默并 settle → 选 0x40 页 → RST master → **校验 STATUS_MASTER 基线必须干净** → 写 3 个 SLV0 寄存器 +（写操作时）DATAWRITE → `MASTER_CONFIG=MASTER_ON|WRITE_ONCE|(slots-1)` → 轮询 `STATUS_MASTER.ENDOP`（同时查 NACK）→ 停 master → **settle 100+250×slots µs** → 复查 STATUS → 读 `SENSOR_HUB_1..total` → 回主页 → 剥离 dummy 拷贝。

它不靠"读两遍"来绕滞后，而是靠 **①RST+读清后的干净基线校验 ②停 master+settle 冻结输出 ③每次重读 STATUS** 三件事保证"读到的字节一定属于本次 arm 的 sub-address"。

---

## 1. 硬件/寄存器事实（先固定这些，否则后面全是猜）

| 名称 | 地址 | 页 | 要点 |
|---|---|---|---|
| `FUNC_CFG_ACCESS` | 0x01 | 全页可访问 | 写 `0x40` 选 sensor-hub 页；写 `0x00` 回主页 |
| `SENSOR_HUB_1..18` | 0x02..0x13 | **仅 0x40 页** | 外部传感器读回的输出寄存器，第 1 字节在 0x02 |
| `MASTER_CONFIG` | 0x14 | 0x40 页 | bit7 `RST_MASTER_REGS`、bit6 `WRITE_ONCE`、bit5 `START_CONFIG`、bit4 `PASS_THROUGH_MODE`、bit3 **必须为 0**、bit2 `MASTER_ON`、bit1:0 `AUX_SENS_ON`=(slots-1) |
| `SLV0_ADD` | 0x15 | 0x40 页 | bit7:1 = 7 位地址，bit0 = R/W（0 写 1 读） |
| `SLV0_SUBADD` | 0x16 | 0x40 页 | 从机寄存器地址（多 slot 时每 slot 递增 data 字节数） |
| `SLV0_CONFIG` | 0x17 | 0x40 页 | bit7:5 `SHUB_ODR[2:0]`、**bit4 必须为 0**、bit3 `BATCH_EXT_SENS_x_EN`、bit2:0 `NUMOP[2:0]` |
| `SLV1_*` | 0x18/0x19/0x1A | 0x40 页 | SLV1_CONFIG 的 bit4 **必须为 1**（F:97 注释，DS13476 Table 79） |
| `DATAWRITE_SLV0` | 0x21 | 0x40 页 | 写事务要写出的那 1 个字节 |
| `STATUS_MASTER` | 0x22 | **仅 0x40 页** | bit7 `WR_ONCE_DONE`、bit6..3 = SLAVE3..0_NACK、bit1:0=0、bit0 `SENS_HUB_ENDOP`；**读清**（每次读等于取走一次快照；DS 未逐字写 “clear on read”，以 ST sensor-hub 惯例 + fork 实测为准，fork 的 `// Clear the old read-clear ENDOP` 就是据此） |
| `STATUS_MASTER_MAINPAGE` | 0x48 | 主页 | 同一位定义的镜像（fork 不用；`SENSOR_HUB_x` 没有主页镜像，读完必须回主页） |

**DS 明确的三条硬约束**（决定了整条时序的形态）：

1. `RST_MASTER_REGS`：“Resets master logic **and output registers**. Must be set to 1 and then set to 0.” → 只有它能把 `SENSOR_HUB_x` 清干净；**一次失败/未完成的从机事务不会清输出寄存器**，输出保持上一次内容。
2. `WRITE_ONCE`：“Slave 0 write operation is performed only at the first sensor hub cycle.” → **它只限制“写”**；读模式下一旦 `MASTER_ON=1`，master 会**每个 sensor-hub 周期（= 加速度计/陀螺 DRDY）都重新读一次从机**，输出寄存器被不断刷新。fork 的常量注释就是这么写的：`LSM6DSV_WRITE_ONCE 0x40 // Limits writes only; does not make reads single-shot.`（F:90）
3. `SHUB_ODR[2:0]`：000=1.875 Hz，001=15，010=30，011=60，100=120(默认)，**101=240**，110=480，111=保留 → fork 的 `0xA0` 就是“ODR=240 Hz、NUMOP=0、bit4=0”，官方 `0xA0|numop` 同义；上游最初的 `0xC0` 是 480 Hz（也合法，只是更激进）。
   `MASTER_CONFIG.START_CONFIG=0`：hub 的触发源是**加速度计/陀螺 data-ready**，所以没有 accel ODR 时 hub 永远不动。

QMC6309 侧（与本 bug 直接相关）：`0x00` CHIP_ID=0x90、`0x01..0x06` 三轴数据、**`0x09` STATUS1（DRDY=bit0、OVFL=bit1，读后自动清）**、`0x0A` CTRL1（MD/OSR/LPF）、`0x0B` CTRL2（SET/RNG/**ODR**/SRT）。地址：QMC6309 在模块上是 **7 位 0x7C**，QMC6309**H** 才是 0x0C（fork 的表注释写得很明确：`sensors_tables.c:494` “QMC6309H (0x0C); QMC6309 uses the separate 0x7C group below”）。

> ⚠️ 注意 `0x0C<<1 = 0x18`、`0x7C<<1 = 0xF8`。你观察到的 `0x18` 既可能是“CTRL2 写入值”（10 Hz 时 `ODR_MASK(1)|RNG_8G = 0x18`），也可能是“0x0C 地址的写字节”，两者在数值上撞车——所以第 8 节的鉴别实验必须做。

---

## 2. 精确事务序列（fork 原文语义）

### 2.1 一次性配置：`lsm_ext_setup(SENSOR_EXT_MODE_I2CM_PROXY)`（F:679-725）

| # | 动作 | 寄存器 | 值 | 延时/条件 |
|---|---|---|---|---|
| 1 | 模式校验 | — | 只接受 OFF / I2C_PASSTHROUGH / I2CM_PROXY，其它 `-EINVAL` | F:681-683 |
| 2 | 作废缓存帧 | — | `ext_frame_valid=false` | F:684 |
| 3 | 停 hub（`lsm_ext_stop_continuous`） | 0x01←**0x40**；0x14←**0x00**；0x01←**0x00** | — | F:685 / 742-762 |
| 4 | settle | — | — | `k_usleep(100 + 250*ext_running_slots)`；boot 时 `ext_running_slots=4` → **1100 µs**，成功后置 0（F:731-739） |
| 5 | **开加速度计** | 0x10 (CTRL1) | `(OP_MODE_XL_HP<<4)|ODR_480Hz = 0x08` | F:711 |
| 6 | 等 accel 真正起振 | — | — | **`k_msleep(5)`**（F:715） |
| 7 | 打开辅助 I²C 上拉 | 0x03 (IF_CFG) | **0x58** = SHUB_PU_EN(0x40)｜PP_OD(0x10)｜H_LACTIVE(0x08) | F:716 |
| 8 | 挂上后端 | — | `ext_prefetch_enabled=true; ext_scanning_mode=true; sensor_interface_ext_configure(&sensor_ext_lsm6dsv)` | F:721-724 |

`ext_scanning_mode`：扫描期=true，`lsm_init()` 里置 false（F:226）。扫描期所有读都走“单次同步事务”，正常运行时 6 字节整帧读走预取路径（第 4 节）。

### 2.2 单次 `ext_write_read(addr, reg, 1, buf, n)`（F:1052-1060 → `lsm_ext_read` F:993-1050）

`dummy=0, word=1`，`n∈[1,18]`。完整寄存器级时序：

```
阶段 A  停止并 settle（lsm_ext_stop_continuous，F:742-762）
        0x01 ← 0x40                      ; 选 sensor-hub 页
        0x14 ← 0x00                      ; MASTER_ON=0
        0x01 ← 0x00                      ; 回主页
        if (ext_running_slots) k_usleep(100 + 250*ext_running_slots)   ; 上一拍可能还在跑
        成功后 ext_running_slots = 0

阶段 B  选页（lsm_ext_begin，F:910-922）
        0x01 ← 0x40

阶段 C  干净基线 + 装载（lsm_ext_arm_quiesced，F:860-908）
        读 0x22 (STATUS_MASTER)          ; 读清，丢弃
        0x14 ← 0x80                      ; RST_MASTER_REGS（清 master 逻辑 + 输出寄存器）
        0x14 ← 0x00                      ; 必须“1→0”
        读 0x22 → status
        if (status & (0x01|0x80|nack_mask)) → -EIO     ; ★干净基线校验，发现残留就失败
        对每个 slot（单字节读 = 1 个 slot）：
            burst_write 3 字节到 (0x15 + 3*slot):
                [ (addr<<1)|0x01, sub, 0xA0 | (0 + n) ]
        0x14 ← 0x04|0x40|(slots-1) = 0x44              ; MASTER_ON|WRITE_ONCE|AUX_SENS_ON=(1-1)
        （写操作时还会：0x21 ← data）

阶段 D  等完成（lsm_ext_wait，F:782-805）
        deadline = now + 100 ms
        loop:
            读 0x22 → status
            if (status & nack_mask)  → -EIO
            if (status & 0x01)       → done     ; SENS_HUB_ENDOP
            if (now >= deadline)     → -ETIMEDOUT
            k_usleep(250)

阶段 E  冻结输出（F:1016-1028）
        0x14 ← 0x00                      ; 停 master，页仍是 0x40
        k_usleep(100 + 250*slots)        ; 1 slot → 350 µs；2 slot → 600 µs；4 slot → 1100 µs
        读 0x22 → stopped_status
        if ((status|stopped_status) & nack_mask) → -EIO   ; 停之前最后一拍的 NACK 也要抓

阶段 F  拷贝输出（F:1029-1037）
        burst_read 0x02..(0x02+total-1)  → staged[]    ; 必须仍在 0x40 页
        0x01 ← 0x00                      ; 回主页（★只有在拷贝完之后）

阶段 G  还原（F:1043-1045，仅"被打断的预取流"需要）
        若有连续流被这次读打断 → lsm_ext_start_continuous(&ext_frame)

阶段 H  解包（lsm_ext_extract，F:839-846）
        for slot: memcpy(buf+off, staged+pos+dummy, data[slot])
```

**失败语义**：任何阶段失败 → `lsm_ext_fail(err)` = `lsm_ext_stop_continuous(SSI_UNREPORTED)`，返回负 errno；**绝不重放**外部事务（F:774-779, 1010）。

### 2.3 单次 `ext_write(addr, {sub, data}, 2)`（F:967-990）
不允许“多字节写”，`num_bytes≠2` → `-EINVAL`。
`begin(addr, sub, NULL, &data)` → 基线校验 → `0x15/0x16/0x17 ← {(addr<<1)|0x00, sub, 0xA0|0}` → `0x21 ← data` → `0x14 ← 0x44` → 等 `WR_ONCE_DONE(0x80)` → `lsm_ext_stop_continuous`（0x01←0x40；0x14←0x00；0x01←0x00；`ext_running_slots=1` → **350 µs** settle）。返回后 hub 保持停止，直到下一次显式读/写。

---

## 3. 逐问回答

### Q1：每一步写了哪些寄存器、什么值、什么顺序、什么延时？
见 §2。把“关键延时”单独钉住：

| 位置 | 数值 | 出处 |
|---|---|---|
| master-off 之后 → 允许再选页/再 arm | `k_usleep(100 + 250×slots)`（1 slot=350 µs，boot 时 4 slot=1100 µs） | F:731-739 |
| 停 master 之后 → 允许读输出 | 同上（1 slot **350 µs**） | F:1016-1020 |
| arm 之后等 ENDOP | 轮询周期 **250 µs**，总超时 **100 ms** | F:200-201, 803 |
| ext_setup 开 accel 之后 | **`k_msleep(5)`** | F:715 |
| RST(0x80) 与写 slave / MASTER_ON 之间 | **无固定延时**（依赖阶段 A 的 settle 已经保证物理事务结束） | F:860-908 |
| 一次逻辑读的总时长 | ≈ 1 个 hub 周期（accel 480 Hz → 2.08 ms）+ 350 µs + 轮询开销 ≈ **2.4~2.6 ms** | — |

### Q2：多字节读与 `SENSOR_HUB_1..N`；dummy / word 语义
- 输出寄存器**从 `SENSOR_HUB_1`(0x02) 开始连续排**，`NUMOP=n` 就有 n 个字节。LSM6DSV 本身**没有**“IMU 级 dummy 字节”。
- `dummy` 是**从机属性**：某些磁强计每次读都会先吐 1~2 个无意义字节（fork 里 BMM350 用 `dummy=2`，`ssi_burst_read_dummy`/`ssi_burst_read_frame` 传入）。语义 = **每个 slot 的开头 dummy 个字节要丢弃**。
- `word` = 从机数据单元宽度（QMC6309 数据 = 2 字节小端；状态 = 1）。`layout()`（F:808-837）保证**只在 word 边界上切 slot**：
  ```
  slot_bytes = fifo ? 6 : 7            // 同步读每 slot 最多 7 字节；FIFO 批量模式每 slot 只有 6 字节
  per_slot   = (slot_bytes - dummy) / word * word
  data[i]    = 依次填到 per_slot 为止，最多 4 个 slot
  total      = Σ(dummy + data[i]) ≤ 18
  ```
  例：QMC6309 6 字节数据读（dummy=0,word=2）→ `slots=1, data=[6], total=6` → 一条事务，`SLV0_CONFIG=0xA0|6=0xA6`，读 `SENSOR_HUB_1..6`，**没有 dummy 要丢**。
  例：18 字节（dummy=0）→ 7+7+4 三个 slot，`sub` 每 slot 递增 7、14，各自重新 arm。
- `extract()` 按 `pos += dummy+data[i]` 跳过每段 dummy，把所有 data 拼回连续 `buf`（F:839-846）。
- 与官方差异：官方 `sensor_ext_ssi_t.ext_burst = 8`，`interface.c` 对 `num_read > 8` 直接把长度**改成 `min_ext_burst`** 而不是分段（O:interface.c:225-227）；且 `SLV0_CONFIG = 0xA0|num_read` 在 `num_read=8` 时变成 `0xA8` → **bit3 = BATCH_EXT_SENS_EN 被置位、NUMOP=0**，8 字节读必坏。fork 把容量做到 18 字节并分段。

### Q3：arm 之后等哪个寄存器的哪个位？读它时 FUNC_CFG_ACCESS 必须 0x40 吗？
- 等 **`STATUS_MASTER`(0x22) 的 bit0 `SENS_HUB_ENDOP`(0x01)**；写事务等 **bit7 `WR_ONCE_DONE`(0x80)**。
- **必须 0x40**：`STATUS_MASTER` 与 `SENSOR_HUB_x` 都是传感器页寄存器。fork 从阶段 B 选页开始，到阶段 F 拷贝完输出，**中间不再回 0x00**；只有 `restore_err`/结束（阶段 F 末）才写 `0x01←0x00`（F:1039）。
- 主页有镜像 `STATUS_MASTER_MAINPAGE`(0x48) 可以查 ENDOP，但 `SENSOR_HUB_x` 没有主页镜像——主页读 0x02 拿不到数据。上游原始代码曾用 0x48 在主页等 ENDOP（且判断方向写反），这是它完全读不到数据的原因之一；现行官方版已回到 0x40 页，页面本身**不是**你这次问题的原因。
- 每次读都是“取走快照”（读清），所以 fork 的等待循环**只以最后一次读到的值为准**，并在停 master 后再读一次做补充判断。

### Q4：`MASTER_CONFIG`（含 slot 位）与 `SLV0_CONFIG`（ODR / NUMOP）怎么算
```
MASTER_CONFIG_arm  = 0x04 /*MASTER_ON*/ | 0x40 /*WRITE_ONCE*/ | (slots - 1)   // AUX_SENS_ON=(slots-1)
                     → 单 slot = 0x44
MASTER_CONFIG_stop = 0x00
MASTER_CONFIG_rst  = 0x80 然后 0x00                     // 必须 1→0
SLV0_CONFIG        = (slot==0 ? 0xA0 : slot==1 ? 0x10 : 0x00)   // 0xA0: SHUB_ODR=101=240Hz, bit4=0
                     | (fifo ? 0x08 /*BATCH_EXT_SENS*/ : 0x00)
                     | numop
numop(read)        = dummy + data[slot]    // 本次真正从从机读的字节数
numop(write)       = 0                     // NUMOP 定义是“读操作个数”，写事务恒为 0
SLV0_ADD           = (addr7 << 1) | (read ? 1 : 0)
SLV0_SUBADD        = sub + offset          // offset 是本 slot 之前已读的 data 字节数
```
QMC6309 实例（addr 0x7C）：读 0x09 → `0x15←0xF9, 0x16←0x09, 0x17←0xA1`；读 6 字节数据 0x01 → `0x15←0xF9, 0x16←0x01, 0x17←0xA6`；写 CTRL2=0x18 → `0x15←0xF8, 0x16←0x0B, 0x17←0xA0, 0x21←0x18`。

### Q5：fork 靠什么避免“读到上一次事务数据”（滞后一拍）
**不是**靠“读两遍”，也不是靠固定延时单独兜底，而是四层叠加：

1. **RST + 读清 + 硬校验基线**（F:860-881）：先读 0x22 丢掉旧快照，再 `0x80→0x00` 复位，再读 0x22；只要 `ENDOP|WR_ONCE_DONE|NACK` 还有残留就返回 `-EIO`，**绝不带着脏状态 arm**。这一步是“上一拍的 ENDOP 把 wait 立刻满足”这个经典坑的真正解药。
2. **停 master 再 settle 才拷贝**（F:1013-1020）：`0x14←0x00` 之后 `k_usleep(100+250×slots)`。注释写得很直白：“Freeze the output before copying it. WRITE_ONCE limits writes only: under preemption the periodic hub may perform multiple physical reads before this disable.”（F:1013-1015）
3. **停完再读一次 STATUS 并取并集检查 NACK**（F:1021-1028）：防止“完成→停止”之间发生的错误溜过去；并且“完成快照”的权威性不被后续读清破坏。
4. **连续/预取模式另加 FIFO fence**（F:937-962）：停 master 并 settle 后先读 `FIFO_STATUS1/2` 记下 `DIFF_FIFO` 作为 `ext_fifo_fence`，之后按“物理 pop 计数”丢弃旧 master 留下的记录；帧用 `partial`/`ready` 双缓冲，SLV0 记录才代表一个新组开始（F:163-192）。

关键行号：基线校验 F:867-881；停+settle F:1016-1020；停后复查 F:1024-1028；FIFO fence F:939-962；等待+NAK F:788-803。

### Q6：`lsm_ext_setup` 里为什么要配加速度计 CTRL1？什么时候写？
- 原因：`MASTER_CONFIG.START_CONFIG=0` 时 **hub 的触发源就是加速度计/陀螺 data-ready**。accel 没有 ODR（或还在起振）时，hub 一个周期都不跑 → `ENDOP` 永不置位 → 无论怎么读都是输出寄存器里的旧字节。fork 源码注释：`// Synchronous sensor-hub transactions need an accel data-ready trigger.`（F:710）；补丁 0002 给官方加的注释同义（O:319-321）。
- 写什么/何时：进入 `I2CM_PROXY` 模式时、**停 hub 并 settle 之后、任何事务之前**，写 `0x10 ← 0x08`（XL 高性能 480 Hz），然后 **`k_msleep(5)`** 让 accel 真正起振，再 `0x03←0x58`（SHUB_PU_EN 上拉）并注册后端（F:711-724）。
- 附带结论：`lsm_init()` 之后如果又改了 ODR（或某种配置把 accel 关掉），必须重新保证 accel 在跑；480 Hz 同时决定了“一次 EXT 读≈2 ms”这个量级（`QMC6309.c` 的 10 ms 超时注释就是按这个来的）。

### Q7：与官方实现的差异清单 + 哪些会导致“读 0x09 得 CTRL2 值”
见 §5、§6。

---

## 4. 预取/连续帧路径（正常运行时 6 字节数据读走这里，官方没有）

- `ext_read_frame(addr, reg, dummy, word, buf, n)`（F:1068-1096）：
  - 扫描中或预取关闭 → 直接走同步 `lsm_ext_read`；
  - 描述符变化 / 流未建立 → `lsm_ext_start_continuous`，**立刻返回 `-EAGAIN`**（第一次不返回数据）；
  - 帧就绪 → `extract` 后返回 0；无帧 → `-EAGAIN`。
- `start_continuous`（F:925-965）用 `fifo=true` 的 layout（每 slot 最多 **6** 字节）并置 `SLV0_CONFIG.bit3=BATCH_EXT_SENS`，与 LSM6DSV 的 FIFO 批量记录（tag 0x0E~0x11 每个 slave 一条 6 字节 payload）对应；`lsm_fifo_read` 里 `lsm_ext_fifo_packet` 按 tag 重组（F:128-193），重组完成才置 `ext_ready_valid`。
- 该模式对**读清型状态位**（QMC6309 的 0x09 DRDY）是破坏性的：后台每个 accel 周期都读一次从机 = 每个周期都把 DRDY 清掉。所以 fork 在 `ext_free_running=true` 下**不依赖 DRDY 判断新数据**，而是用帧就绪 + 时间过滤（`qmc_ext_filter`）。
- ⚠️ 你如果只移植同步路径，记得把 `ext_scanning_mode` 或“持续读会消耗读清状态位”这件事想清楚：**不要一边让 hub 连续读从机、一边指望从机的 DRDY 位还能保持置位。**

---

## 5. 差异清单（逐条，含能否造成你的现象）

图例：✅=已由代码/数据手册证实，⚠️=高度可疑，➖=等价/无害

| # | 项目 | fork | 官方 | 后果 |
|---|---|---|---|---|
| D1 | **NACK 判据** | `ext_active_nack_mask=((1<<slots)-1)<<3`，arm 前/等待中/停后共三处检查（F:865, 792-794, 879-881, 1026） | **显式掩掉**：`LSM6DSV_SHUB_NACK_MASK 0x00 /* disabled: bit3 was tripping as false NACK */`（O:347） | ✅ 唯一能发现“hub 没读到从机”的位被关掉 → 失败事务被当成功、直接把输出寄存器旧字节返回。“bit3 老是触发”= 你的读事务**确实在 NACK**，不是“误报”。**头号嫌疑** |
| D2 | **arm 前干净基线** | 残留 `ENDOP\|DONE\|NACK` → `-EIO`，不带脏状态 arm（F:879-881） | 只做“尽力 drain”，5 ms 到点**照样继续**（O:393-400） | ✅ 旧 ENDOP 可让 `wait` 立刻满足 → 拷贝到上一拍输出（官方注释自己承认“trail by one epoch”，O:451-453） |
| D3 | **arm 前 settle** | 停 master 后 `100+250×n` µs 才选页/RST（F:731-739, 914） | 无（只在 RST 之后睡 200 µs，O:404） | ⚠️ 上一拍物理事务可能仍在写输出/RST 撞上“还在跑的 master” |
| D4 | **停 master 后 settle** | `100+250×slots`，单 slot **350 µs**（F:1020） | 固定 **300 µs**（O:470） | ➖ 边界值，单独不足以解释 |
| D5 | **停后复查 STATUS** | 读 0x22 且与完成快照取并集查 NACK（F:1024-1028） | 无 | ⚠️ 漏掉最后一拍的错误 |
| D6 | **单 epoch vs 两连发** | 一条事务定序（F:993-1050） | `for (attempt=0; attempt<2; attempt++)` 同一读做两遍并返回**第二遍**（O:455-477） | ✅ **对读清型寄存器是灾难**：QMC6309 的 0x09 读一次就清 DRDY/OVFL → 第二遍物理读把 DRDY 清掉后再取值，**驱动永远看到 DRDY=0**。这条能独立、完整解释“DRDY 永不置位”，而且不需要任何时序假设。同时总时长翻倍（≈4.2 ms/次） |
| D7 | **等待轮询** | 250 µs，100 ms 超时，每轮查 NACK（F:200-201, 788-803） | 20 µs，50 ms，NACK 掩掉（O:339-340, 351-369） | ⚠️ 20 µs 轮询把 SPI 占用/竞争放大 10 倍以上；超时窗口减半 |
| D8 | **多字节容量/分段** | 18 字节、4 slot、每 slot 7（同步）/6（FIFO），超宽自动分段（F:98-101, 808-837；F:interface.c:100-147） | ext_burst=8；`num_read>8` 被截成 `min_ext_burst`（O:interface.c:225-227）；`num_read=8` 时 `0xA8` 误置 BATCH_EXT_SENS（O:408） | ✅ 8 字节读必坏；>8 字节静默读错长度 |
| D9 | **slots 位** | `MASTER_CONFIG=0x44\|(slots-1)`（F:903） | 固定 `0x44`（O:414-416） | ➖ 单 slot 等价；多 slot 未实现 |
| D10 | **ext_setup 是否 quiesce** | 先 `stop_continuous`+settle 再配（F:685） | 完全不碰 `0x14`（O:318-326） | ⚠️ 进/出 proxy 模式时 hub 可能仍在跑 |
| D11 | **CTRL1/IF_CFG** | `0x10←0x08`、`k_msleep(5)`、`0x03←0x58`（F:711-716） | 相同（O:321-324，补丁 0002 加的） | ➖ 等价（但仍要保证 `lsm_init` 之后没人把 accel 关掉） |
| D12 | **连续/预取帧** | 有（F:925-965, 1062-1096），且声明 `ext_free_running=true` | 无 | ⚠️ 每次读都付一个 2.08 ms 的 hub 周期；也无法用后台读实现原子帧 |
| D13 | **错误传播** | 负 errno 逐层上抛，失败即停 | 大量 `err \|=` 后**仍然继续读输出并返回 0**（O:469-471）；调用方无法感知失败 | ✅ 让 D1/D2 的错误彻底静音 |
| D14 | **页面处理** | 拷贝完输出才回主页（F:1039） | 相同（O:472） | ➖ 等价（**不是**本次原因） |
| D15 | **接口层分段/占位** | `ssi_ext_read_segmented` 逐段推进 sub、剥每段 dummy（F:interface.c:100-147） | 只有“超宽就改长度”（O:interface.c:225-227） | ⚠️ dummy>0 的器件（BMM350 等）在官方 EXT 下不可用 |
| D16 | **扫描期防“幽灵设备”** | 同地址两个不同寄存器读回同一值 → 判为 stale，拒绝登记（F:scan_ext.c:134-156） | 无（patch 0006 那套 `k_msleep(500)`+6 次重试是在围着它打转） | ⚠️ 官方可能把 **0x0C 幽灵设备**登记成 QMC6309；fork 的表说明真 QMC6309 在 **0x7C**，QMC6309H 才在 0x0C |

---

## 6. 为什么官方会出现“读 0x09 返回 CTRL2 的值”

按证据强度排序，结论是：**官方那条 read 根本不保证“返回的字节来自本次 arm 的 sub=0x09”**；具体是哪条链路断的，用下面的实验一步就能分开。

**R1 ✅（可独立解释“DRDY 永不置位”，且必现）**
`O:455-477` 把每条读做两遍并返回第二遍。QMC6309 的 `0x09` 是**读清**寄存器（DRDY/OVFL 读后自动清）。第二遍物理事务把 DRDY 清掉后再取快照 → 返回给驱动的 `status` 里 bit0 永远为 0 → `qmc_mag_read` 的 `while (!(status & DRDY))` 永远出不来（O:QMC6309.c:184-196）。**这条不依赖任何时序假设，改法就是“一条事务”。**

**R2 ✅（“值错成别的寄存器”的最可能机理）**
`SENSOR_HUB_x` 只有在 `RST_MASTER_REGS` 时才被清；一次失败/未完成的从机事务**保留旧内容**（DS 对 RST_MASTER_REGS 的描述）。官方：
- 把唯一的失败证据 NACK 位关了（O:347），
- arm 前的清 ENDOP 是“超时也继续”（O:393-400），不校验基线，
- 等待只看 `ENDOP`，不校验“这个 ENDOP 属于我这次 arm”，
- 停之前之后都没有 settle/复查（D3/D5）。
于是“拷贝到的 8 个 bit”完全取决于拷贝那一刻输出寄存器里是谁的内容——在“写 CTRL2=0x18 → 读 0x09”这个紧邻序列里，读回 `0x18`（或另一种配置下的 `0x08`）正是“读到上一轮/写事务那一轮残留”的典型表征。官方注释自己写了这个现象的观察（“the first read after arming returns the previous payload”，O:451-453），但用“跑两遍”去糊，而不是把时序做对。

**R3 ⚠️（很可能是 R1/R2 的触发条件）**
真正让事务失败/滞后的外部原因，按可能性：
1. **地址/芯片型号不对**：真 QMC6309 在 **0x7C**（总线字节 0xF8/0xF9），QMC6309**H** 才在 0x0C。patch 0006 把 0x0C 塞进扫描表当“QMC6309”，一旦扫到 0x0C 的“幽灵”（stale 输出）就会把 hub 配到错误地址，之后所有事务 NACK → 输出永远是旧字节。fork 专门写了“Some hubs return stale data rather than NACK for absent slaves”并在扫描里做交叉校验（F:scan_ext.c:134-156）。
2. **hub 还在跑就 RST/重新 arm**（D3），或上一拍的 ENDOP 残留（D2）。
3. **accel 触发没起来**（CTRL1 被后续 ODR 配置改回 0 / 起振未完成）→ 一个周期都不跑。

**R4 ➖（不是原因，排除项）**
页选择、`SLV0_ADD/SUBADD/CONFIG` 的地址与位域、`MASTER_CONFIG=0x44` 的单 slot 编码：官方现行代码这几处与 fork **等价**，不用改。

### 决定性鉴别实验（10 分钟）
1. 把 `O:347` 改成 `0x08`，并在 arm 后/等待中/停 master 后各打印一次 `0x22` 原始值 + 读到的数据，对同一寄存器连读 8 次。
   - `bit3==1` → **事务在 NACK**：先查地址（0x7C vs 0x0C）、IF_CFG 上拉、accel 是否在跑（R3）。
   - `bit3==0` 而值仍是 0x18 → **拷贝时机问题**（R2/D2/D3），按 §7 时序重写即可。
2. 先把 `0x0B` 写成一个不会与任何状态位撞车的值（例如 `0x5A`），再读 `0x09`：
   - 读回 `0x5A` → 读根本没到 mag（旧字节回放，R2/R3）；
   - 读回 `0x00` → 读是通的，之前的 `0x18` 是 CTRL2 值的巧合/滞后。
3. 只做一条事务（删掉 `for attempt` 循环），看 `0x09` 的 bit0 能否置位 → 验证 R1。
4. 确认 mag 型号：QMC6309 = **0x7C** 组（`sensors_tables.c:494, 621-624`），QMC6309H = 0x0C；patch 0006 的 0x0C 重复条目应先撤掉，避免扫描/登记错地址。

---

## 7. 按 fork 语义重写的“单次 write_read”伪代码（可直接翻 C）

```c
/* ---- 编译期常量 ---- */
#define SHUB_PAGE        0x40
#define REG_FUNC_CFG     0x01
#define REG_SHUB1        0x02
#define REG_MASTER_CFG   0x14
#define REG_SLV0_ADD     0x15
#define REG_DATAWRITE    0x21
#define REG_STATUS_MASTER 0x22

#define RST_MASTER_REGS  0x80
#define WRITE_ONCE       0x40
#define MASTER_ON        0x04
#define ENDOP            0x01
#define WR_ONCE_DONE     0x80
#define SHUB_ODR_240HZ   0xA0
#define SHUB_BATCH_EN    0x08

#define POLL_US          250      /* 轮询周期 */
#define TIMEOUT_MS       100      /* 单次事务总超时 */

/* ---- 每次事务前：停 hub 并 settle（lsm_ext_stop_continuous） ---- */
static int ext_quiesce(uint8_t *running_slots, bool *stopped_ok)
{
    int err = 0;
    err |= wreg(REG_FUNC_CFG,   SHUB_PAGE);   /* 0x01 <- 0x40 */
    err |= wreg(REG_MASTER_CFG, 0x00);        /* MASTER_ON=0，停 master */
    err |= wreg(REG_FUNC_CFG,   0x00);        /* 0x01 <- 0x00 */
    if (*running_slots) {                     /* 上一拍物理事务可能还在跑 */
        k_usleep(100 + 250 * (*running_slots));
    }
    *stopped_ok = (err == 0);
    if (!err) *running_slots = 0;
    return err;
}

/* ---- 单次读：addr 7 位，sub 从机寄存器，len 1..18（dummy=0, word=1） ---- */
static uint8_t ext_running_slots = 4;    /* boot 时未知，按最坏 4 个 slot 兜底 */

static int ext_read_once(uint8_t addr, uint8_t sub, uint8_t *out, uint8_t len)
{
    /* 0) 入参：addr<=0x7F, 1<=len<=18；超出 -> -E2BIG */
    uint8_t slots  = (len + 6) / 7;            /* 同步路径每 slot 7 字节 */
    uint8_t data[4];                           /* 各 slot 的数据字节数 */
    uint8_t total  = 0;
    for (uint8_t i = 0, off = 0; off < len; i++) {
        uint8_t n = (len - off > 7) ? 7 : (len - off);
        data[i] = n; total += n; off += n;
    }

    /* 1) 停 hub + settle（此前若是写事务，running_slots=1 -> 350us） */
    bool ok;
    int err = ext_quiesce(&ext_running_slots, &ok);
    if (err) return err;

    /* 2) 选 sensor-hub 页 */
    err  = wreg(REG_FUNC_CFG, SHUB_PAGE);
    if (err) goto fail;

    /* 3) 干净基线：读清旧 ENDOP -> RST -> 必须 1->0 -> 校验全清 */
    {
        uint8_t st;
        uint8_t nack_mask = (uint8_t)(((1u << slots) - 1) << 3);   /* 1 slot -> 0x08 */
        wreg(REG_STATUS_MASTER);                    /* 读清，丢弃 */
        err |= wreg(REG_MASTER_CFG, RST_MASTER_REGS);      /* 0x80 */
        err |= wreg(REG_MASTER_CFG, 0x00);                 /* 必须回 0 */
        err |= rreg(REG_STATUS_MASTER, &st);
        if (err) goto fail;
        if (st & (ENDOP | WR_ONCE_DONE | nack_mask)) {     /* ★残留就失败，绝不带脏状态 arm */
            err = -EIO;
            goto fail;
        }
        ext_running_slots = slots;                 /* 记下“可能有事务在飞” */

        /* 4) 装载 SLV0：地址/子地址/配置（多 slot 时每 slot 一组） */
        for (uint8_t i = 0, off = 0; i < slots; i++) {
            uint8_t cfg = (i == 0) ? SHUB_ODR_240HZ : (i == 1 ? 0x10 : 0x00);
            cfg |= data[i];                        /* NUMOP = dummy + data */
            uint8_t slv[3] = { (uint8_t)((addr << 1) | 0x01),
                               (uint8_t)(sub + off),
                               cfg };
            err |= burst_write(REG_SLV0_ADD + 3 * i, slv, 3);   /* 0x15/0x16/0x17 */
            off += data[i];
        }
        /* 5) 开 master（读模式；WRITE_ONCE 只限制写，读会每周期重复） */
        err |= wreg(REG_MASTER_CFG, MASTER_ON | WRITE_ONCE | (slots - 1));  /* 1 slot -> 0x44 */
        if (err) goto fail;
    }

    /* 6) 等 ENDOP：250us 轮询、100ms 超时、每轮先看 NACK */
    {
        int64_t deadline = k_uptime_get() + TIMEOUT_MS;
        uint8_t st = 0;
        while (true) {
            if (k_uptime_get() >= deadline) { err = -ETIMEDOUT; goto fail; }
            if ((err = rreg(REG_STATUS_MASTER, &st)) != 0) goto fail;
            if (st & nack_mask) { err = -EIO; goto fail; }   /* 从机没应答 */
            if (st & ENDOP) break;                           /* ← 本次 arm 完成 */
            k_usleep(POLL_US);
        }
        /* 7) 冻结输出：停 master（页仍是 0x40），settle 再拷贝 */
        err |= wreg(REG_MASTER_CFG, 0x00);
        k_usleep(100 + 250 * slots);                         /* 1 slot -> 350us */
        {
            uint8_t st2;
            err |= rreg(REG_STATUS_MASTER, &st2);            /* 停后再复查 */
            if (!err && ((st | st2) & nack_mask)) { err = -EIO; goto fail; }
        }
        /* 8) 拷贝输出到 staged（必须仍在 0x40 页） */
        uint8_t staged[18];
        err |= burst_read(REG_SHUB1, staged, total);         /* 0x02..0x02+total-1 */
        if (err) goto fail;
        /* 9) 回主页 */
        err |= wreg(REG_FUNC_CFG, 0x00);
        if (err) goto fail;
        /* 10) 剥 dummy 拼回 out（dummy=0 时就是 memcpy） */
        for (uint8_t i = 0, pos = 0, off = 0; i < slots; i++) {
            memcpy(out + off, staged + pos, data[i]);
            pos += data[i]; off += data[i];
        }
    }
    ext_running_slots = 0;
    return 0;

fail:
    /* 失败也要把 hub 静默（等价 fork 的 lsm_ext_fail -> lsm_ext_stop_continuous），
     * 且绝不重放这条外部事务。 */
    {
        bool ok2;
        ext_quiesce(&ext_running_slots, &ok2);
    }
    return err;
}

/* ---- 单字节写（num_bytes 必须 == 2：{sub, value}） ---- */
static int ext_write_once(uint8_t addr, uint8_t sub, uint8_t value)
{
    uint8_t slots = 1, running_slots = 0;
    /* 阶段与读完全相同：quiesce -> 页0x40 -> RST+基线校验 -> SLV0 = {addr<<1, sub, 0xA0}
       -> DATAWRITE(0x21) <- value -> MASTER_CONFIG=0x44
       -> 等 WR_ONCE_DONE(0x80)（仍需查 NACK）-> 0x14<-0x00 -> settle(350us) -> 页0x00
       不读输出寄存器（写不产生输出），失败不重放。 */
}
```

**返回值处理约定（照抄 fork）**
- 成功 0；`-EINVAL` 参数；`-E2BIG` 超过 18 字节或 slot 装不下；`-ETIMEDOUT` 100 ms 内没 ENDOP/DONE；`-EIO` NACK 或基线不干净。
- 任何失败先 `ext_quiesce()` 再返回；**不要重试/重放同一条外部事务**（外部事务可能有副作用，比如 QMC 的读清状态位、单次测量触发）。
- 调用方（`qmc_mag_read`）不要用“重复读同一个读清寄存器”的方式探测 DRDY；要么单次读后由上层按 ODR 重试，要么改用 fork 的预取帧 + 时间过滤。

---

## 8. 移植检查清单（照着勾）

- [ ] `lsm_ext_stop_continuous` 的 `settle = k_usleep(100 + 250*slots)` 补上（含 boot 时按 4 slot 兜底）。
- [ ] 每次 arm 前：`0x01←0x40` → 读 0x22 → `0x14←0x80` → `0x14←0x00` → 读 0x22 → **残留 `ENDOP|DONE|NACK` 直接 `-EIO`**。
- [ ] `MASTER_CONFIG` arm 值改成 `MASTER_ON|WRITE_ONCE|(slots-1)`（单 slot 仍是 0x44，但别再写死）。
- [ ] `SLV0_CONFIG` = `0xA0 | (fifo?0x08:0) | numop`，`numop` 读=`dummy+data`、写=0；**bit4 保持 0**。
- [ ] 等待：轮询 `0x22`，250 µs/次，超时 100 ms，**每轮先判 NACK(0x08)**，再判 ENDOP(0x01)。
- [ ] 等到 ENDOP 后：`0x14←0x00` → `k_usleep(100+250*slots)` → **再读 0x22 并取并集查 NACK** → 才 `burst_read(0x02, total)`。
- [ ] 拷贝完输出再 `0x01←0x00`；中途失败走 `fail` 路径静默，不重放。
- [ ] **删掉 `for (attempt=0..1)` 两连发**（对 QMC6309 的读清状态位是致命的）。
- [ ] 多字节：容量做到 18 字节、每 slot ≤7（同步）/≤6（FIFO）+ 每 slot dummy 前缀 + word 对齐；接口层超宽要**分段**而不是改长度。
- [ ] `ext_setup(I2CM_PROXY)`：先 quiesce，再 `CTRL1=0x08` + `k_msleep(5)` + `IF_CFG=0x58`；任何改 ODR 的路径之后都要保证 accel 仍在跑。
- [ ] 扫描：加 fork 的“同地址两个不同寄存器读回同一值 → stale，拒绝登记”交叉校验；确认 QMC6309 在 **0x7C**（0x0C 是 QMC6309H），撤掉 patch 0006 的 0x0C 重复条目。

---

## 9. 参考
- LSM6DSV DS13476：SLV0_CONFIG（表 433/434，SHUB_ODR 编码与 bit4 必须为 0）、MASTER_CONFIG（表 427/428，RST_MASTER_REGS / WRITE_ONCE / AUX_SENS_ON）、STATUS_MASTER（表 455/456，WR_ONCE_DONE / SLAVE3..0_NACK / SENS_HUB_ENDOP）、SENSOR_HUB_1（表 391/392）——见 [SLV0_CONFIG](https://www.alldatasheet.co.nz/html-pdf/1447360/STMICROELECTRONICS/LSM6DSV/361559/159/LSM6DSV.html)、[MASTER_CONFIG](https://www.alldatasheet.co.nz/html-pdf/1447360/STMICROELECTRONICS/LSM6DSV/359285/158/LSM6DSV.html)、[STATUS_MASTER](https://www.alldatasheet.co.nz/html-pdf/1447360/STMICROELECTRONICS/LSM6DSV/370655/163/LSM6DSV.html)、[SENSOR_HUB_1](https://www.alldatasheet.co.nz/html-pdf/1447360/STMICROELECTRONICS/LSM6DSV/345641/152/LSM6DSV.html)
- QMC6309 寄存器映射（0x00 ID/0x01..0x06 数据/**0x09 读清状态**/0x0A CTRL1/0x0B CTRL2）：[qmc6309 驱动源码](https://docs.rs/qmc6309/0.1.1/src/qmc6309/register.rs.html)
- QMC6309 模块地址 0x7C 的旁证：[LILYGO T-Beam Supreme](https://wiki.lilygo.cc/products/t-beam-series/t-beam-supreme/)、[OSCORE 硬件手册](https://neobotics.org/images/oscore/oscore-hardware-manual.pdf)
- fork 侧关键实现：`LSM6DSV.c` F:679-725（setup）、F:731-762（settle/stop）、F:782-805（wait）、F:808-846（layout/extract）、F:860-922（arm/begin）、F:925-965（continuous）、F:993-1050（read）、F:1052-1096（write_read/frame）；`scan_ext.c` F:134-156（stale 交叉校验）
- 官方侧待改点：`LSM6DSV.c` O:339-348（常量，NACK 位被掩）、O:351-379（wait/stop）、O:383-420（arm）、O:444-479（write_read 两连发）、O:408（0xA0|num_read）；`interface.c` O:225-227（超宽截断）