# 公共函数：读取 upstream.lock、定位 nrfutil 与 NCS 工具链。
# 由 scripts/ 下的其它脚本 dot-source 使用，不要直接运行。

function Get-CommonValue {
    param(
        [Parameter(Mandatory = $true)][string]$ScriptRoot,
        [Parameter(Mandatory = $true)][string]$Key
    )
    $lock = Join-Path (Split-Path $ScriptRoot -Parent) 'upstream.lock'
    if (-not (Test-Path -LiteralPath $lock)) { return '' }
    foreach ($line in Get-Content -LiteralPath $lock -Encoding UTF8) {
        $t = $line.Trim()
        if (-not $t -or $t.StartsWith('#')) { continue }
        $i = $t.IndexOf('=')
        if ($i -lt 1) { continue }
        if ($t.Substring(0, $i).Trim() -eq $Key) { return $t.Substring($i + 1).Trim() }
    }
    return ''
}

function Find-NrfUtil {
    param([string]$Explicit = '')
    if ($Explicit) {
        if (Test-Path -LiteralPath $Explicit) { return (Resolve-Path -LiteralPath $Explicit).Path }
        throw "找不到指定的 nrfutil: $Explicit"
    }
    if ($env:SLIMEVR_NRFUTIL -and (Test-Path -LiteralPath $env:SLIMEVR_NRFUTIL)) {
        return (Resolve-Path -LiteralPath $env:SLIMEVR_NRFUTIL).Path
    }
    $cmd = Get-Command nrfutil -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $bases = @()
    if ($env:LOCALAPPDATA) { $bases += (Join-Path $env:LOCALAPPDATA 'Programs\nrfconnect') }
    if ($env:ProgramFiles) { $bases += (Join-Path $env:ProgramFiles 'nrfconnect') }
    foreach ($b in $bases) {
        if ($b -and (Test-Path -LiteralPath $b)) {
            $hit = Get-ChildItem -LiteralPath $b -Recurse -Filter 'nrfutil.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($hit) { return $hit.FullName }
        }
    }
    throw '找不到 nrfutil.exe。请安装 nRF Connect for VS Code（自带 nrfutil），或用 -NrfUtil 参数 / 环境变量 SLIMEVR_NRFUTIL 指定。'
}

function Get-ToolchainLaunchArgs {
    # 返回 nrfutil toolchain-manager launch 的公共参数（不含 --chdir 和后面的命令）。
    param(
        [string]$ToolchainPath = '',
        [string]$NcsVersion = ''
    )
    if ($ToolchainPath) {
        if (-not (Test-Path -LiteralPath $ToolchainPath)) { throw "找不到工具链目录: $ToolchainPath" }
        return @('--toolchain-path', (Resolve-Path -LiteralPath $ToolchainPath).Path)
    }
    if ($env:SLIMEVR_TOOLCHAIN) {
        if (-not (Test-Path -LiteralPath $env:SLIMEVR_TOOLCHAIN)) { throw "SLIMEVR_TOOLCHAIN 指向的目录不存在: $env:SLIMEVR_TOOLCHAIN" }
        return @('--toolchain-path', (Resolve-Path -LiteralPath $env:SLIMEVR_TOOLCHAIN).Path)
    }
    if (-not $NcsVersion) {
        if ($env:SLIMEVR_NCS_VERSION) { $NcsVersion = $env:SLIMEVR_NCS_VERSION } else { $NcsVersion = 'v3.1.1' }
    }
    return @('--ncs-version', $NcsVersion)
}
