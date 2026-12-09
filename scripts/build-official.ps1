param(
    [string]$Board = 'promicro_uf2/nrf52840/stackedspi',   # 板级变体（默认堆叠 SPI）
    [switch]$Red,      # 为 red 定制模组（标准 nRF52840+LSM6DSV+QMC6309）构建，产物带 -red 后缀
    [switch]$Pristine,
    [switch]$Daxiong   # 为 Daxiong NICE NANO 等带 SoftDevice 的板子构建（基址 0x26000，产物带 -daxiong 后缀）
)

# 编译 SlimeVR Tracker（官方代码 + patches\tracker 补丁）
# 目录约定：
#   build\.work\    west/CMake 的构建树（缓存、目标文件，体积大，不是固件）
#   build\          只放最终产物：latest.uf2 / latest.hex / 带时间戳的 uf2 / build-info.txt
$ErrorActionPreference = 'Stop'

$CC         = Split-Path $PSScriptRoot -Parent
$APP        = Join-Path $CC 'SlimeVR-Tracker-nRF'
$PATCH_DIR  = Join-Path $CC 'patches\tracker'
$OUT_DIR    = Join-Path $CC 'build'
$WORK_DIR   = if ($Daxiong) { Join-Path $OUT_DIR '.work-daxiong' } elseif ($Red) { Join-Path $OUT_DIR '.work-red' } else { Join-Path $OUT_DIR '.work' }
$TOOLCHAIN  = 'C:\ncs\toolchains\c1a76fddb2'                    # NCS v3.1.1
$BOARD      = $Board

$NRFUTIL = 'C:\Users\ChengCheng\AppData\Local\Programs\nrfconnect\resources\app.asar.unpacked\resources\nrfutil-sandboxes\8.1.1\93-series\0.1.2\bin\nrfutil.exe'
if (-not (Test-Path $NRFUTIL)) {
    $hit = Get-ChildItem "$env:LOCALAPPDATA\Programs\nrfconnect" -Recurse -Filter nrfutil.exe -ErrorAction SilentlyContinue |
           Select-Object -First 1
    if (-not $hit) { throw "找不到 nrfutil.exe，请检查 nRF Connect for VS Code 安装" }
    $NRFUTIL = $hit.FullName
}

if (-not (Test-Path $APP)) { throw "找不到应用仓库: $APP" }
New-Item -ItemType Directory -Force -Path $OUT_DIR, $WORK_DIR | Out-Null

# 构建前确保补丁已应用（无法应用时直接失败，避免静默产出未打补丁的固件）
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'apply-patches.ps1') `
    -RepoDir $APP -PatchDir $PATCH_DIR
if ($LASTEXITCODE -ne 0) { throw '补丁应用失败，构建中止' }

$westArgs = @('build', '--board', $BOARD, '--build-dir', $WORK_DIR)
if ($Pristine) { $westArgs += '--pristine=always' }
$westArgs += 'SlimeVR-Tracker-nRF'
$westArgs += '--'
$westArgs += "-DBOARD_ROOT=$APP"
$westArgs += '-DCMAKE_EXPORT_COMPILE_COMMANDS=OFF'
# overlay 可叠加：-Daxiong 决定基址布局，-Red 决定 UF2 family
$overlays = @()
if ($Daxiong) { $overlays += 'prj_sd.conf' }
if ($Red)     { $overlays += 'prj_red.conf' }
if ($overlays.Count -gt 0) {
    $westArgs += ("-DOVERLAY_CONFIG=" + ($overlays -join ';'))
}

Write-Host "[build] source   = $APP"   -ForegroundColor Cyan
Write-Host "[build] work dir = $WORK_DIR" -ForegroundColor DarkGray
Write-Host "[build] artifacts= $OUT_DIR" -ForegroundColor Cyan
Write-Host "[build] board    = $BOARD" -ForegroundColor Cyan

& $NRFUTIL toolchain-manager launch --toolchain-path $TOOLCHAIN --chdir $CC -- west @westArgs
if ($LASTEXITCODE -ne 0) { throw "build failed: $LASTEXITCODE" }

# 把产物拷到 build 根目录，构建树留在 .work 下
$uf2 = Join-Path $WORK_DIR 'SlimeVR-Tracker-nRF\zephyr\zephyr.uf2'
$merged = Join-Path $WORK_DIR 'merged.hex'
if (-not (Test-Path $uf2)) { throw "没有找到构建产物: $uf2" }

$stamp = (Get-Item $uf2).LastWriteTime.ToString('yyyyMMdd-HHmm')
if ($Daxiong) { $named = Join-Path $OUT_DIR ("SlimeVR-Tracker-nRF_{0}-daxiong.uf2" -f $stamp) }
elseif ($Red) { $named = Join-Path $OUT_DIR ("SlimeVR-Tracker-nRF_{0}-red.uf2" -f $stamp) }
else { $named = Join-Path $OUT_DIR ("SlimeVR-Tracker-nRF_{0}.uf2" -f $stamp) }
Copy-Item -LiteralPath $uf2 -Destination $named -Force
$latestName = if ($Daxiong) { 'latest-daxiong.uf2' } elseif ($Red) { 'latest-red.uf2' } else { 'latest.uf2' }
Copy-Item -LiteralPath $uf2 -Destination (Join-Path $OUT_DIR $latestName) -Force
if (Test-Path $merged) {
    $hexName = if ($Daxiong) { 'latest-daxiong.hex' } elseif ($Red) { 'latest-red.hex' } else { 'latest.hex' }
Copy-Item -LiteralPath $merged -Destination (Join-Path $OUT_DIR $hexName) -Force
}
$rev = (& git -C $APP log -1 --format='%h %ad %s' --date=short 2>$null)
$info = @(
    "board : $BOARD",
    "built : $stamp",
    "source: $rev",
    "uf2   : latest.uf2  ($([math]::Round((Get-Item $uf2).Length/1KB)) KB)"
) -join "`r`n"
Set-Content -LiteralPath (Join-Path $OUT_DIR 'build-info.txt') -Value $info -Encoding UTF8

Write-Host ''
Write-Host "[build] 完成：" -ForegroundColor Green
Get-ChildItem $OUT_DIR -File | Where-Object { $_.Extension -in '.uf2', '.hex' } |
    Select-Object Name, @{n='KB';e={[math]::Round($_.Length/1KB)}}, LastWriteTime | Format-Table -AutoSize
exit 0