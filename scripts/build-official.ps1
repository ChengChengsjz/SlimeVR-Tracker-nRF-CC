param(
    [switch]$Pristine
)

# 编译 SlimeVR Tracker（官方代码 + patches\tracker 补丁）
# SlimeVR-Tracker-nRF-CC 根目录 = west 工作区根目录
$ErrorActionPreference = 'Stop'

$CC         = Split-Path $PSScriptRoot -Parent
$APP        = Join-Path $CC 'SlimeVR-Tracker-nRF'
$PATCH_DIR  = Join-Path $CC 'patches\tracker'
$BUILD_DIR  = Join-Path $CC 'build\official'
$TOOLCHAIN  = 'C:\ncs\toolchains\c1a76fddb2'                    # NCS v3.1.1
$BOARD      = 'promicro_uf2/nrf52840/stackedspi'

$NRFUTIL = 'C:\Users\ChengCheng\AppData\Local\Programs\nrfconnect\resources\app.asar.unpacked\resources\nrfutil-sandboxes\8.1.1\93-series\0.1.2\bin\nrfutil.exe'
if (-not (Test-Path $NRFUTIL)) {
    $hit = Get-ChildItem "$env:LOCALAPPDATA\Programs\nrfconnect" -Recurse -Filter nrfutil.exe -ErrorAction SilentlyContinue |
           Select-Object -First 1
    if (-not $hit) { throw "找不到 nrfutil.exe，请检查 nRF Connect for VS Code 安装" }
    $NRFUTIL = $hit.FullName
}

if (-not (Test-Path $APP)) { throw "找不到应用仓库: $APP" }

# 构建前确保补丁已应用（无法应用时直接失败，避免静默产出未打补丁的固件）
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'apply-patches.ps1') `
    -RepoDir $APP -PatchDir $PATCH_DIR
if ($LASTEXITCODE -ne 0) { throw '补丁应用失败，构建中止' }

$westArgs = @('build', '--board', $BOARD, '--build-dir', $BUILD_DIR)
if ($Pristine) { $westArgs += '--pristine=always' }
$westArgs += 'SlimeVR-Tracker-nRF'
$westArgs += '--'
$westArgs += "-DBOARD_ROOT=$APP"
$westArgs += '-DCMAKE_EXPORT_COMPILE_COMMANDS=OFF'

Write-Host "[build] source = $APP"   -ForegroundColor Cyan
Write-Host "[build] build  = $BUILD_DIR" -ForegroundColor Cyan
Write-Host "[build] board  = $BOARD" -ForegroundColor Cyan

& $NRFUTIL toolchain-manager launch --toolchain-path $TOOLCHAIN --chdir $CC -- west @westArgs
if ($LASTEXITCODE -ne 0) { throw "build failed: $LASTEXITCODE" }

$uf2 = Join-Path $BUILD_DIR 'SlimeVR-Tracker-nRF\zephyr\zephyr.uf2'
if (Test-Path $uf2) {
    Get-Item $uf2 | Select-Object FullName, @{n='KB';e={[math]::Round($_.Length/1KB)}}, LastWriteTime | Format-List
}
exit 0