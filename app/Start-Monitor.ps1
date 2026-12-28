param(
    [switch]$EnableAutoStart,
    [switch]$DisableAutoStart,
    [switch]$NoLaunch,
    [switch]$Quiet
)
$ErrorActionPreference = 'Stop'

# Unblock scripts/XAML downloaded from the internet (Mark-of-the-Web)
foreach ($ext in @('*.ps1', '*.xaml')) {
    Get-ChildItem -LiteralPath $PSScriptRoot -Filter $ext -ErrorAction SilentlyContinue | ForEach-Object {
        try { Unblock-File -LiteralPath $_.FullName -ErrorAction SilentlyContinue } catch {}
    }
}

$rootDir = Split-Path -Parent $PSScriptRoot
$runtime = Join-Path $rootDir 'data'
$env:TEMP = Join-Path $runtime 'temp'
$env:TMP = $env:TEMP
$env:PYTHONDONTWRITEBYTECODE = '1'
[void][IO.Directory]::CreateDirectory($runtime)

. (Join-Path $PSScriptRoot 'Settings.ps1')

if ($DisableAutoStart) {
    Set-MonitorAutoStart $false
    Write-Output '已关闭开机自动监听。'
    exit 0
}

$settings = Get-MonitorSettings
$python = Find-MonitorPython $settings
if (-not $python) {
    $msg = "未检测到 Python 3 环境。`r`n`r`n请前往 https://www.python.org/downloads/ 下载并安装 Python 3（安装时勾选 Add python.exe to PATH）。`r`n本工具仅使用 Python 标准库，无需执行任何 pip install。`r`n`r`n安装完成后重新双击「启动监控.cmd」即可。"
    Write-Output $msg
    if (-not $Quiet) {
        try {
            Add-Type -AssemblyName PresentationFramework
            [void][Windows.MessageBox]::Show($msg, 'Codex Context Monitor', 'OK', 'Information')
        } catch {}
    }
    exit 1
}

if ($EnableAutoStart) {
    Set-MonitorAutoStart $true
    Write-Output '已开启开机自动监听（登录 Windows 后自动在后台等待 Codex）。'
}

if (-not $NoLaunch) {
    $pyWatcher = Join-Path $PSScriptRoot 'watcher.pyw'
    $pythonw = $null
    if ((Split-Path $python -Leaf) -ieq 'pythonw.exe') {
        $pythonw = $python
    } else {
        $sibling = Join-Path (Split-Path $python) 'pythonw.exe'
        if (Test-Path -LiteralPath $sibling) { $pythonw = $sibling }
    }

    $psi = New-Object Diagnostics.ProcessStartInfo
    if ($pythonw -and (Test-Path -LiteralPath $pyWatcher)) {
        $psi.FileName = $pythonw
        $psi.Arguments = '"' + $pyWatcher + '"'
    } else {
        $psWatcher = Join-Path $PSScriptRoot 'Watch-Codex.ps1'
        $psi.FileName = Join-Path $PSHOME 'powershell.exe'
        $psi.Arguments = '-NoLogo -NoProfile -NonInteractive -STA -ExecutionPolicy RemoteSigned -File "' + $psWatcher + '"'
    }
    $psi.WorkingDirectory = $PSScriptRoot
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    [void][Diagnostics.Process]::Start($psi)
    Write-Output '后台监听已启动，打开 Codex 窗口后将自动显示状态栏。'
}

exit 0
