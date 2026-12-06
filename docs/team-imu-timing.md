# IMU / 传感器循环时序报告（team-imu-timing）

> 范围：`src/sensor/`。本轮只读分析，未改任何源码。行号均为 `SlimeVR-Tracker-nRF/src/...`。

## 1. qmc_mag_read 一次调用耗时
调用链：`qmc_mag_read`(QMC6309.c:172) → `ssi_reg_read_byte`/`ssi_burst_read`(interface.c:275/234) → `ssi_write_read`(interface.c:188，EXT 分支 :222-228) → `lsm_ext_write_read`(LSM6DSV.c:471) → `lsm_ext_transaction`(:409)。

一次 EXT 事务（读）的固定开销：
- `lsm_ext_quiesce`(:383)：`k_usleep(1100)` 复位 settle(:387) + 最多 3 轮 × `k_usleep(350)`(:403) = **1.1~2.3ms**。
- hub 执行 + `lsm_ext_wait`(:361)：由 accel DRDY 触发（480Hz，:321 强制），等待约 **0.5~4.2ms**；NACK 则快速返回(:369)。
- 收尾 `k_usleep(350)`(:445) + 读 SENSOR_HUB_1(:452)：**+0.35ms**。

→ 单事务典型 **1.5~6ms**（代码注释写的 1.5ms 偏乐观，未含 hub 等待）；超时路径 `LSM6DSV_SHUB_TIMEOUT_MS=100`(:341) 最坏 **100ms**，返回 -ETIMEDOUT(-116)，非 -5。

`qmc_mag_read`：STAT 轮询预算 5ms(:178)，每轮=1 次事务；成功 = N 次轮询 + 1 次 6B burst → **3~20ms**；失败(Data not ready) = 吃满 5ms(:181-193)；任一事务超时 = **>100ms**。

**是否超预算：是。** low-noise 循环预算 6ms（sensor.c:548 `sensor_update_time_ms=6`，:912 设入）。循环注释(:855-858)称 mag 仅 ~400us，但 EXT mag 实测 3~20ms，一次读即超预算；100ms 超时会停 ~16 个周期、错过 ESB TDMA 窗。当前日志的 -5 是快速 NACK（~1.4-2.3ms/次，139 次≈0.3s/90s），尚非主凶；但超时路径是最大隐患。

## 2. err -5（-EIO）定位
调用链只有 3 处返回 -EIO：
1. `lsm_ext_wait` :369 —— 轮询中读到 NACK(0x08)。
2. `lsm_ext_quiesce` :405 —— 3 轮 RST 后 ENDOP/WR_ONCE_DONE/NACK 仍残留。
3. `lsm_ext_transaction` :449 —— settle 后复读再判 NACK。

超时是 -ETIMEDOUT(:375)，非 -EIO；日志 -5 即以上三处之一。

**判据**：错误率 139/90s≈1.5 次/s，对比 ~10Hz mag × 每读 2~4 次事务 ≈20~40 事务/s，约 4~7%，呈偶发特征，与 QMC6309 忙/转换中 NACK 吻合 → **主因是 :369**。若为 quiesce 残留(:405)，标志真锁死时每个事务都失败（近乎 100%），可排除为主因；:449 需 `lsm_ext_wait` 已见 ENDOP 且无 NACK 后才可能触发，属次因窄竞态。

**改法**：a) 三处用不同 errno/日志（-EIO/-EBUSY/-EPROTO）实测确认；b) NACK 后在 `lsm_ext_transaction` 内做一次有界重试（QMC 忙时 ~1ms 后重读通常成功）；c) 降低 hub 触发速率（slave config :423 现 0xA0=240Hz）或增大读间隔，避免转换中触碰 QMC。

## 3. 磁力计漏扫是否永久不找
机制：`scan_ext` 找不到时写 `*ext_dev_addr=0xFF`(:130)，且对 `>=0x7F` 直接 return -1（“忽略”，:35）。`sensor_scan` 解码时 `addr>0x80 则 &=0x7F`(sensor.c:326-334)，把 0xFF→0x7F；`sensor_scan_write` 把 0x7F 写入 retained(:445-452)，下次开机 `sensor_scan_read` 再读回(:436-440)。

结论：**不是严格永久，而是“粘滞一靴”**——0xFF→0x7F 的那次开机被跳过（scan_ext 直接 -1），再下次开机 0x7F 不大于 0x80 → 回退全量扫描。即漏扫结果每隔一次开机粘滞一次（磁力计在的双数靴会漏检）。当前 0003 补丁的 10 次重试环(:336-345)靠 attempt≥1 时 `addr=0x00` 掩盖了它；**删掉补扫且不修标记，该 bug 立即复现**。

最小补扫（只改 sensor.c，~15 行，无线程/信号量）——修标记解码 + 少量有界重试：

```c
// sensor.c :326 起，替换 & 0x7F 解码
if (sensor_mag_dev.addr > 0x80 && sensor_mag_dev.addr != 0xFF)
	sensor_mag_dev.addr &= 0x7F;   // 仅真实外部地址才解码
else {
	sensor_mag_dev.addr = 0x00;    // 0xFF/0x7F=未找到 → 全量扫描
	sensor_mag_dev_reg = 0xFF;
}
k_msleep(500);                      // 冷启动等 QMC 上电应答
for (int a = 0; a < 3 && mag_id < 0; a++) {
	if (a) { k_msleep(100); sensor_mag_dev.addr = 0x00; sensor_mag_dev_reg = 0xFF; }
	mag_id = sensor_scan_mag_ext(sensor_interface_ext_get(), &sensor_mag_dev.addr, &sensor_mag_dev_reg);
}
```

## 4. EXT 读失败是否应快速失败
**应快速失败。** 当前三处问题：a) STAT 轮询 `do{err|=读}while(DRDY==0 && 超时)`(:181-184) 在 NACK 后仍占满 5ms；b) burst 读失败(:209-211)只打日志，仍把未初始化的 `rawData` 送入 `qmc_mag_process`(:212)；c) 失败后不写 m[]，但 sensor.c:892 `float raw_m[3]` 未初始化、:896 已置 `mag_read=true`，:1023 `memcmp` 把栈垃圾当新磁数据上送。

最小改法（QMC6309.c，约 6 行）：

```c
do { err = ssi_reg_read_byte(SENSOR_INTERFACE_DEV_MAG, QMC6309_STAT_REG, &status); }
while (!err && (status & STAT_DATA_RDY_MASK) == 0 && k_uptime_get() <= timeout);
if (err || (status & STAT_DATA_RDY_MASK) == 0) return;   // 保留上次数据
...
err = ssi_burst_read(SENSOR_INTERFACE_DEV_MAG, QMC6309_OUTX_L_REG, rawData, 6);
if (err) return;                                          // 不处理未初始化数据
qmc_mag_process(rawData, m);
```

另需把“读到有效数据”传回循环，最小是让 `mag_read` 返回 int（sensor.h:97、sensor_none.c:149、sensor.c:897 三处同步），循环内改为 `mag_read = (sensor_mag->mag_read(raw_m) == 0);`，彻底避免垃圾上送。此接口变更 4 文件均在 `src/sensor/` 内。
