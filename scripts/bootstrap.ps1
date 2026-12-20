param(
    [string]$ToolchainPath = '',
    [string]$NrfUtil = '',
    [string]$NcsVersion = '',
    [switch]$SkipSdkUpdate,
    [switch]$UpdateSdk,
    [switch]$SkipOfficialClone
)

# 首次准备（幂等）：检出应用仓库 + 初始化 west 工作区 + 拉取 SDK 依赖。
# 用法： powershell -ExecutionPolicy Bypass -File scripts\bootstrap.ps1
#   -ToolchainPath <目录>  指定 NCS 工具链（默认用 nrfutil toolchain-manager 的 v3.1.1）
#   -SkipSdkUpdate         只初始化 .west，不执行 west update
#   -UpdateSdk             工作区已存在时也执行 west update
#   -SkipOfficialClone     不克隆 official_firmware 参考副本
# 如果下载依赖需要代理，先设置环境变量 HTTPS_PROXY / HTTP_PROXY（脚本不会改代理设置）。

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '_common.ps1')

$CC        = Split-Path $PSScriptRoot -Parent
$APP       = Join-Path $CC 'SlimeVR-Tracker-nRF'
$OFFICIAL  = Join-Path $CC 'official_firmware'
$PATCH_DIR = Join-Path $CC 'patches\tracker'
$URL       = Get-CommonValue -ScriptRoot $PSScriptRoot -Key 'UPSTREAM_URL'
$COMMIT    = Get-CommonValue -ScriptRoot $PSScriptRoot -Key 'UPSTREAM_COMMIT'

if (-not $URL -or -not $COMMIT) { throw 'upstream.lock 不完整（需要 UPSTREAM_URL 与 UPSTREAM_COMMIT）' }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw '找不到 git，请先安装 Git for Windows' }

$nrfutil = Find-NrfUtil -Explicit $NrfUtil
$launch  = Get-ToolchainLaunchArgs -ToolchainPath $ToolchainPath -NcsVersion $NcsVersion
Write-Host "[bootstrap] nrfutil = $nrfutil" -ForegroundColor DarkGray

# 1) 应用仓库
Write-Host '[1/4] 应用仓库 SlimeVR-Tracker-nRF ...' -ForegroundColor Cyan
if (Test-Path (Join-Path $APP '.git')) {
    $head = & git -C $APP log -1 --format='%h %s'
    Write-Host "[1/4] 已存在: $head" -ForegroundColor DarkGray
} else {
    if (Test-Path $APP) { throw "$APP 已存在但不是 git 仓库，请先移走它" }
    Write-Host "       克隆 $URL" -ForegroundColor DarkGray
    & git clone $URL $APP
    if ($LASTEXITCODE -ne 0) { throw "克隆失败: $URL" }
    & git -C $APP checkout -q $COMMIT
    if ($LASTEXITCODE -ne 0) {
        & git -C $APP fetch origin $COMMIT --depth=1
        if ($LASTEXITCODE -ne 0) { throw "无法检出 UPSTREAM_COMMIT: $COMMIT" }
        & git -C $APP checkout -q FETCH_HEAD
        if ($LASTEXITCODE -ne 0) { throw "无法检出 UPSTREAM_COMMIT: $COMMIT" }
    }
    Write-Host "[1/4] 已检出 $COMMIT" -ForegroundColor Green
}

# 2) west 工作区
Write-Host '[2/4] west 工作区 ...' -ForegroundColor Cyan
$needUpdate = $false
if (Test-Path (Join-Path $CC '.west\config')) {
    Write-Host '[2/4] .west 已存在' -ForegroundColor DarkGray
    if ($UpdateSdk) { $needUpdate = $true }
} else {
    & $nrfutil toolchain-manager launch @launch --chdir $CC -- west init -l SlimeVR-Tracker-nRF
    if ($LASTEXITCODE -ne 0) { throw 'west init 失败' }
    $needUpdate = -not $SkipSdkUpdate
}

# 3) SDK 依赖
if ($needUpdate) {
    Write-Host '[3/4] west update（首次会下载 SDK 依赖，可能较慢）...' -ForegroundColor Cyan
    & $nrfutil toolchain-manager launch @launch --chdir $CC -- west update
    if ($LASTEXITCODE -ne 0) { throw 'west update 失败' }
} else {
    Write-Host '[3/4] 跳过 west update（需要更新 SDK 时加 -UpdateSdk）' -ForegroundColor DarkGray
}

# 4) 参考副本
Write-Host '[4/4] official_firmware 参考副本 ...' -ForegroundColor Cyan
if ($SkipOfficialClone) {
    Write-Host '[4/4] 已跳过' -ForegroundColor DarkGray
} elseif (Test-Path (Join-Path $OFFICIAL '.git')) {
    Write-Host '[4/4] 已存在' -ForegroundColor DarkGray
} else {
    & git clone -q $URL $OFFICIAL
    if ($LASTEXITCODE -ne 0) { throw "克隆失败: $OFFICIAL" }
    & git -C $OFFICIAL checkout -q $COMMIT
    Write-Host '[4/4] 已克隆' -ForegroundColor DarkGray
}

# 补丁应用检查（不通过说明 upstream.lock 的提交与补丁不匹配）
Write-Host '[check] 应用补丁检查 ...' -ForegroundColor Cyan
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'apply-patches.ps1') -RepoDir $APP -PatchDir $PATCH_DIR
if ($LASTEXITCODE -ne 0) { throw '补丁无法应用：upstream.lock 指向的提交和 patches\tracker 不匹配' }

Write-Host ''
Write-Host '[ok] 准备完成。下一步：' -ForegroundColor Green
Write-Host '  powershell -ExecutionPolicy Bypass -File scripts\build-official.ps1'
exit 0
