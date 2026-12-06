# 编译 SlimeVR Tool 为单文件 exe
# 用法：powershell -NoProfile -ExecutionPolicy Bypass -File tool\build-exe.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$src = Join-Path $PSScriptRoot 'slimevr_tool.py'
$py = 'C:\Users\ChengCheng\AppData\Local\Programs\Python\Python312\python.exe'
if (-not (Test-Path $py)) {
    $cmd = Get-Command python -ErrorAction SilentlyContinue
    if (-not $cmd) { throw '找不到 python' }
    $py = $cmd.Source
}
# 确认该解释器装了 PyInstaller / pyserial
& $py -c "import PyInstaller, serial" 2>$null
if ($LASTEXITCODE -ne 0) {
    throw "解释器 $py 缺少 PyInstaller 或 pyserial，请先：`n  $py -m pip install pyinstaller pyserial"
}

Push-Location $PSScriptRoot
try {
    & $py -m PyInstaller --noconfirm --clean --onefile --windowed `
        --name SlimeVRTool `
        --distpath (Join-Path $PSScriptRoot 'dist') `
        --workpath (Join-Path $PSScriptRoot 'build_pyi') `
        --specpath (Join-Path $PSScriptRoot 'build_pyi') `
        $src
    if ($LASTEXITCODE -ne 0) { throw "PyInstaller 失败 ($LASTEXITCODE)" }
    $exe = Join-Path $PSScriptRoot 'dist\SlimeVRTool.exe'
    if (-not (Test-Path $exe)) { throw "没有生成 $exe" }
    $out = Join-Path $root 'scripts\SlimeVRTool.exe'
    Copy-Item -LiteralPath $exe -Destination $out -Force
    Write-Host ("[ok] {0}  ({1:N1} MB)" -f $out, ((Get-Item $out).Length / 1MB)) -ForegroundColor Green
} finally {
    Pop-Location
}
