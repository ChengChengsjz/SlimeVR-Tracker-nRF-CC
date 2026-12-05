<#
    把编译好的 SlimeVR Tracker UF2 拷进 NICENANO 盘（UF2 引导模式）。
    只做文件拷贝，不碰串口/DFU/引导区。
#>
param(
    [string]$Uf2 = '',
    [string]$DriveLetter = ''
)

$ErrorActionPreference = 'Stop'
$CC = Split-Path $PSScriptRoot -Parent

if ([string]::IsNullOrWhiteSpace($Uf2)) {
    $cand = Join-Path $CC 'build\official\SlimeVR-Tracker-nRF\zephyr\zephyr.uf2'
    if (Test-Path $cand) { $Uf2 = $cand }
}
if ([string]::IsNullOrWhiteSpace($Uf2)) {
    $cand = Get-ChildItem (Join-Path $CC 'build') -Recurse -Filter 'zephyr.uf2' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($cand) { $Uf2 = $cand.FullName }
}

if ([string]::IsNullOrWhiteSpace($Uf2) -or -not (Test-Path -LiteralPath $Uf2 -PathType Leaf)) {
    Write-Host "[flash] 找不到固件: $Uf2" -ForegroundColor Red
    Write-Host "[flash] 先运行编译任务（SlimeVR: 编译 Tracker），成功后再刷。" -ForegroundColor Yellow
    exit 1
}

$src = Get-Item -LiteralPath $Uf2
Write-Host ("[flash] 固件: {0}  ({1} KB, {2})" -f $src.FullName, [math]::Round($src.Length / 1KB), $src.LastWriteTime) -ForegroundColor Cyan

function Find-Uf2Volume {
    if (-not [string]::IsNullOrWhiteSpace($DriveLetter)) {
        $dl = ($DriveLetter -replace '[:\\]', '').ToUpperInvariant()
        $v = Get-Volume -DriveLetter $dl -ErrorAction SilentlyContinue
        if ($v) { return @{ Letter = "$($v.DriveLetter):"; Label = $v.FileSystemLabel } }
        throw "指定的盘符 $dl`: 不存在"
    }
    Get-Volume -ErrorAction SilentlyContinue |
        Where-Object { $_.DriveLetter -and $_.FileSystemLabel -eq 'NICENANO' } |
        Select-Object -First 1 |
        ForEach-Object { @{ Letter = "$($_.DriveLetter):"; Label = $_.FileSystemLabel } }
}

try { $vol = Find-Uf2Volume } catch { Write-Host "[flash] $($_.Exception.Message)" -ForegroundColor Red; exit 1 }

if (-not $vol) {
    Write-Host "[flash] 等待 NICENANO 盘出现（最多 90 秒）..." -ForegroundColor Yellow
    Write-Host "[flash] 请让 Tracker 进入 UF2 引导：串口发 dfu / 双击复位键 / 重新插拔" -ForegroundColor Yellow
    $deadline = (Get-Date).AddSeconds(90)
    while ((Get-Date) -lt $deadline -and -not $vol) {
        Start-Sleep -Milliseconds 500
        try { $vol = Find-Uf2Volume } catch { $vol = $null }
    }
}

if (-not $vol) {
    Write-Host "[flash] 90 秒内没等到卷标为 NICENANO 的盘，退出。" -ForegroundColor Red
    exit 1
}

$dest = "$($vol.Letter)\"
Write-Host "[flash] 目标盘: $dest  (卷标: $($vol.Label))" -ForegroundColor Cyan
Copy-Item -LiteralPath $src.FullName -Destination $dest -Force
Write-Host "[flash] 已拷贝: $($src.Name) -> $dest  设备会自动重启" -ForegroundColor Green
exit 0