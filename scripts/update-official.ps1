param(
    [switch]$NoBuild,
    [switch]$SkipPatch
)

# 官方固件更新流水线：拉取官方最新代码 -> 打补丁 -> 编译
# 用法：  powershell -File scripts\update-official.ps1
#         powershell -File scripts\update-official.ps1 -NoBuild

$ErrorActionPreference = 'Stop'

$CC        = Split-Path $PSScriptRoot -Parent
$APP       = Join-Path $CC 'SlimeVR-Tracker-nRF'
$REFERENCE = Join-Path $CC 'official_firmware'
$PATCH_DIR = Join-Path $CC 'patches\tracker'

$env:HTTPS_PROXY = 'http://127.0.0.1:7890'
$env:HTTP_PROXY  = 'http://127.0.0.1:7890'

if (-not (Test-Path $APP)) { throw "找不到应用仓库: $APP" }

Write-Host '[1/4] 拉取官方最新代码 ...' -ForegroundColor Cyan
& git -C $APP fetch origin main --depth=1
if ($LASTEXITCODE -ne 0) { throw 'git fetch 失败' }
& git -C $APP reset --hard FETCH_HEAD
if ($LASTEXITCODE -ne 0) { throw 'git reset 失败' }
$rev = & git -C $APP log -1 --format='%h %ad %s' --date=short
Write-Host "[1/4] 最新提交: $rev" -ForegroundColor Green

# 同步参考 clone（与构建无关，仅用于对照/生成补丁）
if (Test-Path $REFERENCE) {
    & git -C $REFERENCE fetch origin main --depth=1 2>$null
    if ($LASTEXITCODE -eq 0) { & git -C $REFERENCE reset --hard FETCH_HEAD 2>$null | Out-Null }
}

if (-not $SkipPatch) {
    Write-Host '[2/4] 应用补丁 ...' -ForegroundColor Cyan
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'apply-patches.ps1') `
        -RepoDir $APP -PatchDir $PATCH_DIR
    if ($LASTEXITCODE -ne 0) {
        throw '补丁无法应用：官方代码可能已变更，请更新 patches\tracker 里的补丁'
    }
} else {
    Write-Host '[2/4] 跳过补丁' -ForegroundColor Yellow
}

if ($NoBuild) { Write-Host '[3/4] -NoBuild，结束'; exit 0 }

Write-Host '[3/4] 编译 Tracker ...' -ForegroundColor Cyan
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'build-official.ps1') -Pristine
if ($LASTEXITCODE -ne 0) { throw '编译失败' }

$uf2 = Join-Path $CC 'build\official\SlimeVR-Tracker-nRF\zephyr\zephyr.uf2'
if (Test-Path $uf2) {
    Write-Host "[4/4] 固件: $uf2" -ForegroundColor Green
    Get-Item $uf2 | Select-Object FullName, @{n='KB';e={[math]::Round($_.Length/1KB)}}, LastWriteTime | Format-List
}
exit 0