# SlimeVR Tracker nRF（官方固件 + 补丁集 + 构建脚本）

面向 DIY **ProMicro nRF52840 + LSM6DSV + QMC6309** 堆叠板的 SlimeVR 追踪器固件维护仓库。

本仓库**不收录**上游应用代码和 NCS SDK（体积大、由 west 管理），只放：

- `patches/tracker/` —— 我们对上游应用仓库的补丁（编号 = 应用顺序）
- `scripts/` —— 自举 / 构建 / 补丁管理脚本
- `docs/` —— 文档（索引见 [docs/README.md](docs/README.md)）
- `upstream.lock` —— 补丁对应的上游快照（仓库 URL + 提交号）

应用仓库和 SDK 由 `scripts/bootstrap.ps1` 一键检出/准备好。

## 从零开始（3 步）

**前置**：Windows + PowerShell 5.1+、Git、nRF Connect for VS Code（自带 `nrfutil`），并在 nRF Connect 里安装 **nRF Connect SDK v3.1.1** 工具链。

```powershell
# 1) 克隆本仓库
git clone https://github.com/ChengChengsjz/SlimeVR-Tracker-nRF-CC.git
cd SlimeVR-Tracker-nRF-CC

# 2) 首次准备（幂等）：检出应用仓库 + 初始化 west 工作区 + 拉取 SDK 依赖
powershell -ExecutionPolicy Bypass -File scripts\bootstrap.ps1

# 3) 编译正式固件 -> build\latest.uf2
powershell -ExecutionPolicy Bypass -File scripts\build-official.ps1
```

刷写：双击板子复位键进入 UF2 引导，把 `build\latest.uf2` 拖进 `NICENANO` 盘；或用图形化工具 [SlimeVR-nRF-Tool](https://github.com/ChengChengsjz/SlimeVR-nRF-Tool)。

> - 需要下载依赖的代理时，先设 `$env:HTTPS_PROXY` / `$env:HTTP_PROXY`（脚本不会改代理设置）
> - 脚本找不到工具链 / `nrfutil` 时：给脚本加 `-ToolchainPath <NCS 工具链目录>`、`-NrfUtil <nrfutil.exe>`，或设环境变量 `SLIMEVR_TOOLCHAIN` / `SLIMEVR_NRFUTIL` / `SLIMEVR_NCS_VERSION`

## 仓库结构（哪些入库、哪些自动生成）

| 路径 | 来源 | 说明 |
|---|---|---|
| `scripts/` | **入库** | `bootstrap` / `apply-patches` / `build-official` / `build-fake` / `update-official` / `make-patch` |
| `patches/tracker/` | **入库** | 补丁集，编号即应用顺序；编译前自动 apply |
| `docs/` | **入库** | 文档 |
| `upstream.lock` | **入库** | 补丁对应的上游应用仓库 URL + 提交号 |
| `SlimeVR-Tracker-nRF/` | bootstrap 克隆 | 上游应用仓库（固件源码在这里；由补丁修改） |
| `official_firmware/` | bootstrap 克隆 | 上游原始副本（对照用，只读） |
| `.west/`、`nrf/`、`zephyr/`、`modules/`、`nrfxlib/`、`bootloader/`、`tools/`、`test/` | `west update` | NCS SDK 依赖，不要手改 |
| `build/` | 编译生成 | 产物与构建缓存 |

除前 4 类外都在 `.gitignore` 里，由脚本重建。**要改固件代码，改 `SlimeVR-Tracker-nRF\src\`，然后把改动导出到 `patches/tracker/` 提交。**

## 常用命令

| 命令 | 作用 |
|---|---|
| `scripts\bootstrap.ps1` | 首次准备 / 修复环境（幂等） |
| `scripts\build-official.ps1` | 正式固件 → `build\latest.uf2`（+ `latest.hex`） |
| `scripts\build-official.ps1 -Pristine` | 全量重编 |
| `scripts\build-official.ps1 -Board <板名>` | 其它板级变体（默认 `promicro_uf2/nrf52840/stackedspi`） |
| `scripts\build-official.ps1 -Daxiong` | 带 SoftDevice 的板子（基址 0x26000）→ `latest-daxiong.uf2` |
| `scripts\build-official.ps1 -Red` | red 定制模组（UF2 family 0x239A00B3）→ `latest-red.uf2` |
| `scripts\build-fake.ps1` | 排障固件（假传感器数据）→ `build\fake.uf2` |
| `scripts\update-official.ps1` | 按 `upstream.lock` 检出上游 → 打补丁 → 编译 |
| `scripts\update-official.ps1 -Latest` | 跟随上游 main（补丁可能需要重做） |
| `scripts\make-patch.ps1 -Name <名> -Files <文件...>` | 把应用仓库当前改动导出为下一个编号的补丁 |
| `scripts\apply-patches.ps1 -RepoDir <app> -PatchDir <dir>` | 单独应用补丁（一般由构建脚本自动调用） |

编译/烧录细节见 [docs/编译与烧录指南.md](docs/编译与烧录指南.md)，环境见 [docs/编译环境.md](docs/编译环境.md)。

## 怎么改代码

1. 在 `SlimeVR-Tracker-nRF\src\...` 里修改（这就是上游固件源码）
2. `scripts\build-official.ps1` 编译验证
3. 把改动生成 / 更新到补丁：
   - 新增补丁：`scripts\make-patch.ps1 -Name <名字> -Files src/xxx.c`
   - 更新已有补丁：`scripts\make-patch.ps1 -Name <旧名> -Number <旧编号> -Files <...> -Force`
4. 提交 `patches\tracker\` 的变化（应用仓库本身不入库）

完整步骤、补丁规则和常见坑见 [docs/开发流程.md](docs/开发流程.md)。

## 上游与相关仓库

- **上游（本仓库是其 fork）**：[SlimeVR/SlimeVR-Tracker-nRF](https://github.com/SlimeVR/SlimeVR-Tracker-nRF)
- **本仓库**：[ChengChengsjz/SlimeVR-Tracker-nRF-CC](https://github.com/ChengChengsjz/SlimeVR-Tracker-nRF-CC)
- **接收器（dongle）固件**：[ChengChengsjz/SlimeVR-Tracker-nRF-Receiver-CC](https://github.com/ChengChengsjz/SlimeVR-Tracker-nRF-Receiver-CC)（fork 自官方接收器）
- **刷写 / 调试工具**：[ChengChengsjz/SlimeVR-nRF-Tool](https://github.com/ChengChengsjz/SlimeVR-nRF-Tool)
- **参考实现**：
  - [jitingcn/SlimeVR-Tracker-nRF](https://github.com/jitingcn/SlimeVR-Tracker-nRF) —— EXT 连续预取、看门狗 UF2 回落方案的来源
  - [SlimeVR/SlimeVR-Server](https://github.com/SlimeVR/SlimeVR-Server) —— HID / 协议对照

> 本仓库虽然是上游的 fork，但内容是**包装层**（补丁 + 脚本 + 文档）；上游应用代码不入库，由 `scripts/bootstrap.ps1` 按 `upstream.lock` 检出。
> `main` 是我们自己的提交；`upstream-snapshot` 分支保留上游快照，便于对照。
