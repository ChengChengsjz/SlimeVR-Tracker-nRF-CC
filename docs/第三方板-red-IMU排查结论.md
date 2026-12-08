# 第三方板：red 定制 IMU 排查结论（已更正）

## 最终结论（更正）

**这颗定制模组是完好的：LSM6DSV + QMC6309 两个传感器都能正常识别和使用。**

```
sensor_scan_spi: Valid device found using register: 0x8F (value: 0x70)
sensor: Found LSM6DSV
sensor: Scanning bus for magnetometer through IMU I2CM
sensor_scan_ext: Valid device found at address: 0x7C (register: 0x00, value: 0x90)
sensor: Found QMC6309
```

`info` 显示 `IMU: LSM6DSV`、`Magnetometer: QMC6309`，SlimeVR 里也能看到磁力计。
**直接用标准 `latest.uf2` 即可，不需要专用固件。**

## 之前为什么会误判（重要教训）

排查过程中多次观察到 `LSM6DSV: External read failed (err -5)`，据此得出过"磁力计不存在"的错误结论。
实际原因是**探测手段本身污染了被测对象**：

1. **`hubprobe` / `hubregs` 会写 `MASTER_CONFIG` / `IF_CFG`**
   在 hub 页里盲写这些寄存器，会把 sensor-hub 的配置改坏；之后所有 hub 访问都失败，
   表现出来就是全地址 `-EIO`。重新 `scan`（或重启）后配置被重置，立刻又能读到 0x90。

2. **探测时机**
   刚刷完固件立刻探测，模组（含磁力计供电/上电时序）还没稳定。

3. **回读不可信**
   某次 `hubregs` 读到主页寄存器全 `0xFF`（MISO 悬空特征），说明当时总线状态本身不正常，
   拿这种读数做判断必然出错。

## 正确的排查顺序（给以后用）

1. **只信驱动自己的路径**：刷完固件 → 等启动扫描跑完 → 看日志里
   `Valid device found at address: 0x7C (value: 0x90)` 和 `Found QMC6309`
2. **不要用盲写 hub 配置的方式探测**；要探测就只读，不写
3. 探测前先 `scan` 重置传感器状态，探测后再 `scan` 恢复
4. `info` 里的 `Magnetometer: <型号>` 只是配置标签，**不能**作为"检测到了"的证据；
   要看 `scan` 日志里的 `value: 0x90`

## 保留下来的诊断命令（都在标准固件里，控制台命令）

| 命令 | 作用 | 注意 |
|---|---|---|
| `dump` | 打印 IMU 寄存器 0x00–0x3F | 只读 |
| `rdtest` | 单字节读 vs 突发读对比 | 只读 |
| `rawtest` | 多种读法 + 重新配置 SPI 后对比 | 只读 |
| `pagetest` | 验证 `FUNC_CFG_ACCESS` 页切换 | 只读 |
| `dummy <n>` | 运行时切换 SPI `dummy_reads` | **改成非 0 会让固件卡死** |
| `pause` | 暂停传感器主循环 | 用 `scan` 恢复 |
| `wrtest <n>` | 写 `CTRL1_XL` 验证写生效性 | **会关断 IMU 并触发设备重启** |
| `hubprobe` / `hubregs` | hub 配置矩阵 / 寄存器自检 | **会写 hub 配置，可能破坏状态，用完必须 `scan`** |

## 本厂板相关的两条硬结论（已 A/B 验证）

1. **`ssi` 不能加互斥**：实测启用后 `scan` 找不到 IMU，禁用后立刻恢复
2. **`dummy_reads` 必须保持 0**：改成 1 会让固件卡在传感器初始化
