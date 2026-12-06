<#
    SlimeVR Tracker 快速刷写菜单（交互式）
    用法：双击 ../flash-menu.cmd 或
          powershell -NoProfile -ExecutionPolicy Bypass -File flash-menu.ps1
#>
param(
    [switch]$DryRun   # 仅演示：不真正写盘
)

$ErrorActionPreference = 'Stop'

$FW_ROOT = Split-Path $PSScriptRoot -Parent
$CC_ROOT = Join-Path $FW_ROOT 'SlimeVR-Tracker-nRF-CC'
if (-not (Test-Path $CC_ROOT)) {
    # 本文件同时也放在 CC 的 scripts/ 下，此时 CC 根就是上一级目录
    if (Test-Path (Join-Path $FW_ROOT 'SlimeVR-Tracker-nRF')) { $CC_ROOT = $FW_ROOT }
}

# 记住上一次选择的固件/串口，方便连续刷多块板
$script:LastUf2 = $null
$script:LastCom = $null

function Write-Title {
    Clear-Host
    Write-Host '==================================================' -ForegroundColor DarkCyan
    Write-Host '   SlimeVR Tracker 快速刷写（UF2 / NICENANO）' -ForegroundColor Cyan
    Write-Host '==================================================' -ForegroundColor DarkCyan
    Write-Host ("   工作区: {0}" -f $CC_ROOT) -ForegroundColor DarkGray
    Write-Host ''
}

function Get-BuildDir {
    Join-Path $CC_ROOT 'build'
}

function Find-LatestUf2 {
    $build = Get-BuildDir
    if (-not (Test-Path $build)) { return $null }
    # 构建脚本的约定产物
    $latest = Join-Path $build 'latest.uf2'
    if (Test-Path $latest) { return (Get-Item -LiteralPath $latest) }
    # 退回：build 根目录下的 uf2（按时间取最新），不看 .work 构建树
    Get-ChildItem $build -Filter '*.uf2' -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

function Get-AllUf2 {
    $build = Get-BuildDir
    if (-not (Test-Path $build)) { return @() }
    Get-ChildItem $build -Filter '*.uf2' -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending
}

function Find-Uf2Volume {
    Get-Volume -ErrorAction SilentlyContinue |
        Where-Object { $_.DriveLetter -and $_.FileSystemLabel -eq 'NICENANO' } |
        Select-Object -First 1
}

function Get-TrackerComPorts {
    $ports = [System.IO.Ports.SerialPort]::GetPortNames() | Sort-Object
    return @($ports)
}

function Send-DfuCommand([string]$Port) {
    try {
        $sp = New-Object System.IO.Ports.SerialPort $Port, 115200, ([System.IO.Ports.Parity]::None), 8, ([System.IO.Ports.StopBits]::One)
        $sp.DtrEnable = $true
        $sp.Open()
        Start-Sleep -Milliseconds 600
        $sp.DiscardInBuffer()
        $sp.Write("`r`ndfu`r`n")
        Start-Sleep -Milliseconds 400
        try { $sp.Close() } catch {}
        return $true
    } catch {
        Write-Host ("  串口 {0} 打不开：{1}" -f $Port, $_.Exception.Message) -ForegroundColor Yellow
        return $false
    }
}

function Wait-Uf2Volume([int]$TimeoutSec = 30) {
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $vol = Find-Uf2Volume
        if ($vol) { return $vol }
        Start-Sleep -Milliseconds 300
    }
    return $null
}

function Wait-Uf2VolumeGone([int]$TimeoutSec = 30) {
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        if (-not (Find-Uf2Volume)) { return $true }
        Start-Sleep -Milliseconds 300
    }
    return $false
}

function Enter-Bootloader {
    $vol = Find-Uf2Volume
    if ($vol) {
        Write-Host ("  已经处于 UF2 引导：{0}: (NICENANO)" -f $vol.DriveLetter) -ForegroundColor Green
        return $vol
    }

    $coms = Get-TrackerComPorts
    if ($coms.Count -eq 0) {
        Write-Host '  没有可用串口：请插上 Tracker，或手动双击复位键进入 UF2。' -ForegroundColor Yellow
        return Wait-Uf2Volume 45
    }

    Write-Host '  当前串口：' -NoNewline
    Write-Host ($coms -join ', ') -ForegroundColor Cyan
    $pick = $script:LastCom
    if (-not $pick -or ($coms -notcontains $pick)) {
        # 优先选带 "USB 串行" 的 Tracker；这里直接让用户选，避免误发到 Dongle
        $pick = Read-Host ("  选择 Tracker 所在串口（回车用 {0}）" -f $coms[0])
        if ([string]::IsNullOrWhiteSpace($pick)) { $pick = $coms[0] }
    } else {
        Write-Host ("  使用上次的串口: {0}" -f $pick) -ForegroundColor DarkGray
    }
    $script:LastCom = $pick

    Write-Host ("  向 {0} 发送 dfu ..." -f $pick) -ForegroundColor Cyan
    [void](Send-DfuCommand $pick)

    Write-Host '  等待 NICENANO 盘出现（最多 30 秒，必要时双击复位键）...' -ForegroundColor Yellow
    return Wait-Uf2Volume 30
}

function Invoke-Flash([string]$Uf2Path) {
    if ([string]::IsNullOrWhiteSpace($Uf2Path) -or -not (Test-Path -LiteralPath $Uf2Path -PathType Leaf)) {
        Write-Host ("  固件不存在：{0}" -f $Uf2Path) -ForegroundColor Red
        return
    }
    $src = Get-Item -LiteralPath $Uf2Path
    Write-Host ''
    Write-Host ("  固件: {0}" -f $src.FullName) -ForegroundColor Cyan
    Write-Host ("         {0} KB, 编译于 {1}" -f [math]::Round($src.Length/1KB), $src.LastWriteTime) -ForegroundColor DarkGray

    $vol = Enter-Bootloader
    if (-not $vol) {
        Write-Host '  没等到 NICENANO 盘，放弃。' -ForegroundColor Red
        return
    }

    $dest = "$($vol.DriveLetter):\"
    Write-Host ("  写入 {0} ..." -f $dest) -ForegroundColor Cyan
    if ($DryRun) {
        Write-Host '  [DryRun] 跳过实际写盘' -ForegroundColor Yellow
    } else {
        try {
            Copy-Item -LiteralPath $src.FullName -Destination $dest -Force
        } catch {
            Write-Host ("  写入失败：{0}" -f $_.Exception.Message) -ForegroundColor Red
            Write-Host '  提示：写入时设备重启属于正常现象，可重试一次。' -ForegroundColor Yellow
            return
        }
        Write-Host '  已写入，等待设备重启 ...' -ForegroundColor Green
        [void](Wait-Uf2VolumeGone 30)
        Write-Host '  完成：固件已刷入。' -ForegroundColor Green
    }
    $script:LastUf2 = $src.FullName
}

function Show-FirmwareList {
    $list = @(Get-AllUf2)
    if ($list.Count -eq 0) {
        Write-Host ('  在 {0} 下没有找到 .uf2，请先编译。' -f (Get-BuildDir)) -ForegroundColor Yellow
        return @()
    }
    Write-Host '  可用固件：' -ForegroundColor Cyan
    for ($i = 0; $i -lt $list.Count; $i++) {
        Write-Host ("   [{0}] {1}" -f ($i + 1), $list[$i].FullName)
        Write-Host ("        {0} KB, {1}" -f [math]::Round($list[$i].Length/1KB), $list[$i].LastWriteTime) -ForegroundColor DarkGray
    }
    return $list
}

function Show-Status {
    Write-Title
    Write-Host '  当前状态' -ForegroundColor Cyan
    $vol = Find-Uf2Volume
    if ($vol) {
        Write-Host ("   NICENANO 盘: {0}:  已就绪" -f $vol.DriveLetter) -ForegroundColor Green
    } else {
        Write-Host '   NICENANO 盘: 未发现（Tracker 未进入 UF2 引导）' -ForegroundColor Yellow
    }
    $coms = Get-TrackerComPorts
    if ($coms.Count -gt 0) {
        Write-Host ("   串口: {0}" -f ($coms -join ', ')) -ForegroundColor Cyan
    } else {
        Write-Host '   串口: 无' -ForegroundColor Yellow
    }
    $latest = Find-LatestUf2
    if ($latest) {
        Write-Host ("   最新固件: {0}  ({1} KB, {2})" -f $latest.FullName, [math]::Round($latest.Length/1KB), $latest.LastWriteTime) -ForegroundColor Cyan
    } else {
        Write-Host '   最新固件: 未找到（先编译）' -ForegroundColor Yellow
    }
    Write-Host ''
    [void](Read-Host '  按回车返回菜单')
}


# ---------------- 引脚自检 ----------------
function Invoke-PinTest {
    Write-Title
    $coms = Get-TrackerComPorts
    if (-not $coms -or $coms.Count -eq 0) {
        Write-Host '  没有检测到 tracker 串口。' -ForegroundColor Yellow
        Write-Host '  说明：pintest 需要固件里包含该命令（排障固件 fake.uf2 已包含）。' -ForegroundColor DarkGray
        return
    }
    Write-Host '  可用串口:' -ForegroundColor Cyan
    for ($i = 0; $i -lt $coms.Count; $i++) {
        Write-Host ("   [{0}] {1}" -f ($i + 1), $coms[$i])
    }
    Write-Host ''
    $sel = Read-Host '  选择串口编号（回车取消）'
    if ([string]::IsNullOrWhiteSpace($sel)) { return }
    $idx = 0
    if (-not [int]::TryParse($sel.Trim(), [ref]$idx) -or $idx -lt 1 -or $idx -gt $coms.Count) {
        Write-Host '  编号无效' -ForegroundColor Red
        Start-Sleep -Seconds 1
        return
    }
    $port = $coms[$idx - 1]
    Write-Host ''
    Write-Host ("  正在对 {0} 运行引脚自检..." -f $port) -ForegroundColor Cyan
    Write-Host '  提示：结果在 IMU 未焊接时最准确；已焊时芯片会负载焊盘。' -ForegroundColor DarkGray
    Write-Host ''
    $sp = $null
    try {
        $sp = New-Object System.IO.Ports.SerialPort $port, 115200, ([System.IO.Ports.Parity]::None), 8, ([System.IO.Ports.StopBits]::One)
        $sp.DtrEnable = $true
        $sp.Encoding = [System.Text.Encoding]::UTF8
        $sp.Open()
        Start-Sleep -Milliseconds 800
        [void]$sp.ReadExisting()
        $sp.Write("`r`npintest`r`n")
        $deadline = (Get-Date).AddSeconds(6)
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 150
            $chunk = $sp.ReadExisting()
            if ($chunk) { Write-Host $chunk -NoNewline }
        }
        Write-Host ''
    } catch {
        Write-Host ("  串口操作失败: {0}" -f $_.Exception.Message) -ForegroundColor Red
    } finally {
        if ($sp -and $sp.IsOpen) {
            try {
                $sp.Write("`r`nreboot`r`n")
                Start-Sleep -Milliseconds 300
                $sp.Close()
            } catch { }
        }
    }
    Write-Host ''
    Write-Host '  已发送 reboot 恢复 SPI 引脚。' -ForegroundColor DarkGray
}

# ---------------- 主循环 ----------------
while ($true) {
    Write-Title
    $latest = Find-LatestUf2
    if ($latest) {
        Write-Host ("  最新固件: {0}" -f $latest.Name) -ForegroundColor DarkGray
        Write-Host ("            {0}  ({1} KB)" -f $latest.DirectoryName, [math]::Round($latest.Length/1KB)) -ForegroundColor DarkGray
    } else {
        Write-Host '  最新固件: 未找到，请先编译（SlimeVR: 编译 Tracker）' -ForegroundColor Yellow
    }
    Write-Host ''
    Write-Host '   0) 刷入排障固件（fake.uf2）' -ForegroundColor Magenta
    Write-Host '   1) 刷入最新编译固件（自动进 UF2 并写入）' -ForegroundColor White
    Write-Host '   2) 从列表选择固件刷入'
    Write-Host '   3) 只进入 UF2 引导 / 查看当前状态'
    Write-Host '   4) 运行引脚自检（pintest：检查 SPI/CS/INT 引脚是否损坏）' -ForegroundColor Magenta
    Write-Host '   5) 退出'
    Write-Host ''
    $choice = Read-Host '  请输入 0-5'

    switch ($choice.Trim()) {
        '0' {
            $fake = Join-Path (Get-BuildDir) 'fake.uf2'
            if (Test-Path $fake) {
                Invoke-Flash $fake
            } else {
                Write-Host '  没有 fake.uf2，请先运行 scripts\build-fake.ps1 编译排障固件' -ForegroundColor Yellow
                Start-Sleep -Seconds 2
            }
            Write-Host ''
            [void](Read-Host '  按回车返回菜单')
        }
        '1' {
            $uf2 = Find-LatestUf2
            if (-not $uf2) {
                Write-Host '  没有可刷的固件，先编译。' -ForegroundColor Yellow
                Start-Sleep -Seconds 2
                continue
            }
            Invoke-Flash $uf2.FullName
            Write-Host ''
            [void](Read-Host '  按回车返回菜单')
        }
        '2' {
            Write-Title
            $list = @(Show-FirmwareList)
            if ($list.Count -eq 0) { Start-Sleep -Seconds 2; continue }
            $sel = Read-Host '  输入编号，或直接拖入/粘贴 UF2 路径（回车取消）'
            if ([string]::IsNullOrWhiteSpace($sel)) { continue }
            $sel = $sel.Trim().Trim('"').Trim("'")
            $idx = 0
            if (-not [int]::TryParse($sel, [ref]$idx)) {
                # 不是编号就当成路径处理
                Invoke-Flash $sel
                Write-Host ''
                [void](Read-Host '  按回车返回菜单')
                continue
            }
            if ($idx -lt 1 -or $idx -gt $list.Count) { Write-Host '  编号超出范围' -ForegroundColor Red; Start-Sleep -Seconds 1; continue }
            Invoke-Flash $list[$idx - 1].FullName
            Write-Host ''
            [void](Read-Host '  按回车返回菜单')
        }
        '3' {
            Write-Title
            $vol = Enter-Bootloader
            if ($vol) {
                Write-Host ("  已进入 UF2 引导：{0}:" -f $vol.DriveLetter) -ForegroundColor Green
            } else {
                Write-Host '  未能进入 UF2 引导（可双击复位键后重试）。' -ForegroundColor Yellow
            }
            Write-Host ''
            [void](Read-Host '  按回车返回菜单')
        }
        '4' {
            Invoke-PinTest
            Write-Host ''
            [void](Read-Host '  按回车返回菜单')
        }
        '5' { return }
        default {
            Write-Host '  请输入 0、1、2、3、4 或 5' -ForegroundColor Red
            Start-Sleep -Milliseconds 800
        }
    }
}