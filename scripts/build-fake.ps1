param(
    [switch]$Pristine,
    [switch]$Daxiong,  # 为 Daxiong NICE NANO 等带 SoftDevice 的板子构建（应用基址 0x26000，产物带 -daxiong 后缀）
    [string]$ToolchainPath = '',
    [string]$NrfUtil = '',
    [string]$NcsVersion = ''
)

# 编译排障专用固件（假传感器数据：三相加速度 / 45° 斜轴陀螺仪 / XY 平面磁力计）
# 产物：build\fake.uf2（本厂板） / build\fake-daxiong.uf2（-Daxiong）
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '_common.ps1')

$CC         = Split-Path $PSScriptRoot -Parent
$APP        = Join-Path $CC 'SlimeVR-Tracker-nRF'
$PATCH_DIR  = Join-Path $CC 'patches\tracker'
$OUT_DIR    = Join-Path $CC 'build'
$WORK_DIR   = if ($Daxiong) { Join-Path $OUT_DIR '.work-fake-daxiong' } else { Join-Path $OUT_DIR '.work-fake' }
$BOARD      = 'promicro_uf2/nrf52840/stackedspi'

if (-not (Test-Path (Join-Path $CC '.west'))) {
    throw "还没有 west 工作区（缺少 $CC\.west）。先运行 scripts\bootstrap.ps1"
}
if (-not (Test-Path $APP)) {
    throw "找不到应用仓库: $APP。先运行 scripts\bootstrap.ps1"
}

$NRFUTIL = Find-NrfUtil -Explicit $NrfUtil
$LAUNCH  = Get-ToolchainLaunchArgs -ToolchainPath $ToolchainPath -NcsVersion $NcsVersion

New-Item -ItemType Directory -Force -Path $OUT_DIR, $WORK_DIR | Out-Null

& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'apply-patches.ps1') `
    -RepoDir $APP -PatchDir $PATCH_DIR
if ($LASTEXITCODE -ne 0) { throw '补丁应用失败，构建中止' }

$westArgs = @('build', '--board', $BOARD, '--build-dir', $WORK_DIR)
if ($Pristine) { $westArgs += '--pristine=always' }
$westArgs += 'SlimeVR-Tracker-nRF'
$westArgs += '--'
$westArgs += "-DBOARD_ROOT=$APP"
$westArgs += '-DCMAKE_EXPORT_COMPILE_COMMANDS=OFF'
$overlay = 'prj_fake.conf'
if ($Daxiong) { $overlay = 'prj_fake.conf;prj_sd.conf' }
$westArgs += "-DOVERLAY_CONFIG=$overlay"

Write-Host "[fake-build] board = $BOARD" -ForegroundColor Magenta

& $NRFUTIL toolchain-manager launch @LAUNCH --chdir $CC -- west @westArgs
if ($LASTEXITCODE -ne 0) { throw "build failed: $LASTEXITCODE" }

$uf2 = Join-Path $WORK_DIR 'SlimeVR-Tracker-nRF\zephyr\zephyr.uf2'
if (-not (Test-Path $uf2)) { throw "没有找到构建产物: $uf2" }
$fakeName = if ($Daxiong) { 'fake-daxiong.uf2' } else { 'fake.uf2' }
Copy-Item -LiteralPath $uf2 -Destination (Join-Path $OUT_DIR $fakeName) -Force

Write-Host ''
Write-Host "[fake-build] 完成：build\$fakeName  (排障假数据固件)" -ForegroundColor Green
if ($Daxiong) { Write-Host "[fake-build] 注意：Daxiong 布局，只能刷到 DXNICEBOOT 等带 SoftDevice 的板子" -ForegroundColor Yellow }
exit 0
