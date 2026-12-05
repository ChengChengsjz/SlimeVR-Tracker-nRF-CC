param(
    [string]$Port = '',
    [int]$Baud = 115200
)

$ErrorActionPreference = 'Stop'

# 没指定 -Port 时列出当前串口并询问（「打开串口监视」任务走这条路径）
if ([string]::IsNullOrWhiteSpace($Port)) {
    $names = [System.IO.Ports.SerialPort]::GetPortNames() | Sort-Object
    if ($names) {
        Write-Host ('[串口] 当前可用: {0}' -f ($names -join ', ')) -ForegroundColor Cyan
    } else {
        Write-Host '[串口] 当前没有识别到任何 COM 口。' -ForegroundColor Yellow
    }
    $Port = Read-Host '请输入串口名（例如 COM5）'
}

if ([string]::IsNullOrWhiteSpace($Port)) {
    Write-Host '[串口] 没有提供串口名，退出。' -ForegroundColor Red
    exit 1
}

Write-Host "串口 $Port @ $Baud   (Ctrl+C 退出)" -ForegroundColor Cyan

$sp = [System.IO.Ports.SerialPort]::new($Port, $Baud, [System.IO.Ports.Parity]::None, 8, [System.IO.Ports.StopBits]::One)
$sp.DtrEnable = $true
$sp.ReadTimeout = 500
try {
    $sp.Open()
} catch {
    Write-Host "[串口] 打开 $Port 失败: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host '[串口] 检查设备是否插好、COM 号是否正确（设备管理器 → 端口 (COM 和 LPT)）' -ForegroundColor Yellow
    exit 1
}

try {
    while ($true) {
        try {
            $chunk = $sp.ReadExisting()
            if ($chunk) { Write-Host -NoNewline $chunk }
        } catch {
            # 读超时，继续
        }
        Start-Sleep -Milliseconds 50
    }
} finally {
    if ($sp.IsOpen) { $sp.Close() }
    Write-Host "`n[串口已关闭]" -ForegroundColor Yellow
}