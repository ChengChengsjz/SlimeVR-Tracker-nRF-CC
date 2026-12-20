param(
    [switch]$NoBuild,
    [switch]$SkipPatch,
    [switch]$Latest,          # 跟随上游 main（默认按 upstream.lock 的已知可用提交）
    [string]$ToolchainPath = '',
    [string]$NrfUtil = '',
    [string]$NcsVersion = ''
)

# 官方固件更新流水线：检出上游代码 -> 打补丁 -> 编译
# 默认检出 upstream.lock 记录的提交；-Latest 才跟随上游 main（补丁可能需要重新生成）。
#   powershell -File scripts\update-official.ps1
#   powershell -File scripts\update-official.ps1 -NoBuild
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '_common.ps1')

$CC        = Split-Path $PSScriptRoot -Parent
$APP       = Join-Path $CC 'SlimeVR-Tracker-nRF'
$REFERENCE = Join-Path $CC 'official_firmware'
$PATCH_DIR = Join-Path $CC 'patches\tracker'
$URL       = Get-CommonValue -ScriptRoot $PSScriptRoot -Key 'UPSTREAM_URL'
$COMMIT    = Get-CommonValue -ScriptRoot $PSScriptRoot -Key 'UPSTREAM_COMMIT'

if (-not $URL -or -not $COMMIT) { throw 'upstream.lock 不完整（需要 UPSTREAM_URL 与 UPSTREAM_COMMIT）' }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw '找不到 git，请先安装 Git for Windows' }

Write-Host '[1/4] 检出上游代码 ...' -ForegroundColor Cyan
if (-not (Test-Path (Join-Path $APP '.git'))) {
    & git clone $URL $APP
    if ($LASTEXITCODE -ne 0) { throw "克隆失败: $URL" }
}
if ($Latest) {
    & git -C $APP fetch origin main --depth=1
    if ($LASTEXITCODE -ne 0) { throw 'git fetch 失败' }
    & git -C $APP reset --hard FETCH_HEAD
    if ($LASTEXITCODE -ne 0) { throw 'git reset 失败' }
    Write-Host '[1/4] 已切到上游最新（-Latest）：补丁可能需要重新生成' -ForegroundColor Yellow
} else {
    & git -C $APP cat-file -e "$COMMIT^{commit}"
    if ($LASTEXITCODE -ne 0) {
        & git -C $APP fetch origin $COMMIT
        if ($LASTEXITCODE -ne 0) { throw "无法取得上游提交: $COMMIT" }
    }
    & git -C $APP reset --hard $COMMIT
    if ($LASTEXITCODE -ne 0) { throw 'git reset 失败' }
    Write-Host "[1/4] 已检出 $COMMIT（upstream.lock）" -ForegroundColor Green
}
# 清掉补丁创建过的未跟踪文件（app.overlay / watchdog / selftest / prj_*.conf），
# 否则再次应用补丁会报 already exists in working directory
& git -C $APP clean -fd | Out-Null
$rev = & git -C $APP log -1 --format='%h %ad %s' --date=short
Write-Host "[1/4] 当前提交: $rev" -ForegroundColor Green

# 同步参考 clone（与构建无关，仅用于对照/生成补丁）
if (Test-Path (Join-Path $REFERENCE '.git')) {
    & git -C $REFERENCE fetch origin | Out-Null
    if ($LASTEXITCODE -eq 0) {
        if ($Latest) { & git -C $REFERENCE reset --hard origin/main | Out-Null }
        else { & git -C $REFERENCE reset --hard $COMMIT | Out-Null }
    }
}

if (-not $SkipPatch) {
    Write-Host '[2/4] 应用补丁 ...' -ForegroundColor Cyan
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'apply-patches.ps1') -RepoDir $APP -PatchDir $PATCH_DIR
    if ($LASTEXITCODE -ne 0) {
        if ($Latest) {
            throw '补丁无法应用：上游已改动。请按 docs\开发流程.md 更新补丁，或去掉 -Latest 用 upstream.lock 的提交'
        } else {
            throw '补丁无法应用：upstream.lock 的提交与 patches\tracker 不匹配，需要按 docs\开发流程.md 更新补丁'
        }
    }
} else {
    Write-Host '[2/4] 跳过补丁' -ForegroundColor Yellow
}

if ($NoBuild) { Write-Host '[3/4] -NoBuild，结束'; exit 0 }

Write-Host '[3/4] 编译 Tracker ...' -ForegroundColor Cyan
$buildArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot 'build-official.ps1'), '-Pristine')
if ($ToolchainPath) { $buildArgs += @('-ToolchainPath', $ToolchainPath) }
if ($NrfUtil) { $buildArgs += @('-NrfUtil', $NrfUtil) }
if ($NcsVersion) { $buildArgs += @('-NcsVersion', $NcsVersion) }
& powershell @buildArgs
if ($LASTEXITCODE -ne 0) { throw '编译失败' }

$uf2 = Join-Path $CC 'build\latest.uf2'
if (Test-Path $uf2) {
    Write-Host "[4/4] 固件: $uf2" -ForegroundColor Green
    Get-Item $uf2 | Select-Object FullName, @{n='KB';e={[math]::Round($_.Length/1KB)}}, LastWriteTime | Format-List
} else {
    throw "没有找到产物: $uf2"
}
exit 0
