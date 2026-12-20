param(
    [Parameter(Mandatory = $true)][string]$Name,
    [Parameter(Mandatory = $true)][string[]]$Files,
    [int]$Number = 0,
    [switch]$Force
)

# 把应用仓库里对指定文件的当前改动导出成一个补丁文件（新增或覆盖）。
# 用法：
#   powershell -ExecutionPolicy Bypass -File scripts\make-patch.ps1 -Name mag-scan-retry -Files src/connection/sensor.c,src/connection/sensor.h
#   -Number  指定补丁编号（默认 = 现有最大编号 + 1）
#   -Force   目标编号已存在时覆盖（用于更新一个已有补丁）
$ErrorActionPreference = 'Stop'

# 兼容 powershell -File 把逗号分隔参数当成单个字符串的情况
$Files = @($Files | ForEach-Object { $_ -split ',' } | Where-Object { $_ })

$CC        = Split-Path $PSScriptRoot -Parent
$APP       = Join-Path $CC 'SlimeVR-Tracker-nRF'
$PATCH_DIR = Join-Path $CC 'patches\tracker'

if (-not (Test-Path (Join-Path $APP '.git'))) {
    throw "找不到应用仓库: $APP（先运行 scripts\bootstrap.ps1）"
}
if ($Name -match '[\\/:*?"<>|]') { throw "补丁名不能包含路径字符: $Name" }
if (-not (Test-Path -LiteralPath $PATCH_DIR)) { New-Item -ItemType Directory -Path $PATCH_DIR | Out-Null }

foreach ($f in $Files) {
    if (-not (Test-Path -LiteralPath (Join-Path $APP $f))) { throw "应用仓库里没有这个文件: $f" }
}

if ($Number -le 0) {
    $max = 0
    Get-ChildItem -LiteralPath $PATCH_DIR -Filter '*.patch' -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.Name -match '^(\d{4})-') {
            $n = [int]$Matches[1]
            if ($n -gt $max) { $max = $n }
        }
    }
    $Number = $max + 1
}

$out = Join-Path $PATCH_DIR ("{0:D4}-{1}.patch" -f $Number, $Name)
if ((Test-Path -LiteralPath $out) -and -not $Force) {
    throw "补丁已存在: $out（更新已有补丁请加 -Force）"
}

$tmp = [IO.Path]::GetTempFileName()
# 未跟踪的新文件需要 intent-to-add 才会出现在 git diff 里
& git -C $APP add -N -- @Files | Out-Null
& git -C $APP diff "--output=$tmp" -- @Files
$diffCode = $LASTEXITCODE
& git -C $APP reset -q -- @Files | Out-Null
if ($diffCode -ne 0) {
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    throw 'git diff 失败'
}
$len = (Get-Item -LiteralPath $tmp).Length
if ($len -eq 0) {
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    throw '这些文件在当前应用仓库里没有改动，没有可写出的补丁。'
}
Move-Item -LiteralPath $tmp -Destination $out -Force
Write-Host "[patch] 已生成 $out ($([math]::Round($len/1KB,1)) KB)" -ForegroundColor Green
Write-Host '下一步：编译会自动 apply-patches；也可先跑 scripts\apply-patches.ps1 验证。' -ForegroundColor DarkGray
exit 0
