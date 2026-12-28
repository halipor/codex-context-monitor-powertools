$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$appDir = $PSScriptRoot
$rootDir = Split-Path -Parent $appDir
$releaseDir = Join-Path $rootDir 'release'
$zipPath = Join-Path $releaseDir 'CodexContextMonitor-Portable.zip'
$stageRoot = Join-Path $rootDir 'data\temp\release-stage'
$stageDir = Join-Path $stageRoot 'CodexContextMonitor'
$stageApp = Join-Path $stageDir 'app'

if (Test-Path -LiteralPath $stageRoot) { Remove-Item -LiteralPath $stageRoot -Recurse -Force }
[void][IO.Directory]::CreateDirectory($stageApp)
[void][IO.Directory]::CreateDirectory($releaseDir)

$rootFiles = @(
    '启动监控.cmd',
    '退出监控.cmd',
    '开启开机自启.cmd',
    '关闭开机自启.cmd',
    '使用说明.txt'
)

$appFiles = @(
    'Overlay.ps1',
    'Overlay.xaml',
    'Settings.ps1',
    'Start-Monitor.ps1',
    'Watch-Codex.ps1',
    'Quit.ps1',
    'locales.json',
    'pricing.json',
    'monitor.py',
    'billing.py',
    'active_chat.py',
    'watcher.pyw',
    'launch.pyw'
)

foreach ($f in $rootFiles) {
    $src = Join-Path $rootDir $f
    if (-not (Test-Path -LiteralPath $src)) { throw ('Missing root file: ' + $src) }
    Copy-Item -LiteralPath $src -Destination (Join-Path $stageDir $f) -Force
}

foreach ($f in $appFiles) {
    $src = Join-Path $appDir $f
    if (-not (Test-Path -LiteralPath $src)) { throw ('Missing app file: ' + $src) }
    Copy-Item -LiteralPath $src -Destination (Join-Path $stageApp $f) -Force
}

# Verify zero hardcoded personal paths leaked into the shareable package
$leakPattern = '[A-Za-z]:\\Users\\[^\\]+|[A-Za-z]:\\ANACONDA'
$leaks = @()
Get-ChildItem -LiteralPath $stageDir -Recurse -File | ForEach-Object {
    $hits = Select-String -LiteralPath $_.FullName -Pattern $leakPattern -ErrorAction SilentlyContinue
    if ($hits) {
        foreach ($h in $hits) {
            $leaks += ($_.Name + ':' + $h.LineNumber + ': ' + $h.Line.Trim())
        }
    }
}
if ($leaks.Count -gt 0) {
    throw ("Hardcoded personal paths found in release staging:`n" + ($leaks -join "`n"))
}

if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
[IO.Compression.ZipFile]::CreateFromDirectory($stageDir, $zipPath, [IO.Compression.CompressionLevel]::Optimal, $true)
Remove-Item -LiteralPath $stageRoot -Recurse -Force

$info = Get-Item -LiteralPath $zipPath
Write-Output ('OK: ' + $info.FullName + ' (' + [Math]::Round($info.Length / 1KB, 1) + ' KB)')
