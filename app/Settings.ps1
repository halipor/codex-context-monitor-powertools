function Get-MonitorSettings {
 $settings=@{python=$null;language='auto'}
 foreach ($path in @((Join-Path $runtime 'settings.json'))) {
  if (Test-Path -LiteralPath $path) {
   try { $data=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($key in @('python','language')) {if ($null -ne $data.$key) {$settings[$key]=$data.$key}}
   } catch {}
  }
 }
 return $settings
}
function Find-MonitorPython($settings) {
 $rootDir=Split-Path -Parent $PSScriptRoot
 # 1. Bundled portable Python (if shipped alongside the app)
 foreach ($rel in @('python\pythonw.exe','python\python.exe','runtime\python\pythonw.exe','runtime\python\python.exe')) {
  $p=Join-Path $rootDir $rel
  if (Test-Path -LiteralPath $p) {return $p}
 }
 # 2. Explicit user override in settings.json
 if ($settings.python -and (Test-Path -LiteralPath $settings.python)) {return $settings.python}
 # 3. py.exe launcher (standard python.org installer)
 $launcher=Get-Command py.exe -ErrorAction SilentlyContinue
 if ($launcher) {
  $candidate=(& $launcher.Source -3 -c 'import sys; print(sys.executable)' 2>$null | Select-Object -First 1)
  if ($candidate -and (Test-Path -LiteralPath $candidate) -and ($candidate -notlike '*\Microsoft\WindowsApps\*')) {
   $windowless=Join-Path (Split-Path $candidate) 'pythonw.exe'
   if (Test-Path -LiteralPath $windowless) {return $windowless}
   return $candidate
  }
 }
 # 4. PATH lookup (skip Microsoft Store stub)
 foreach ($name in @('pythonw.exe','python.exe')) {
  $candidate=Get-Command $name -ErrorAction SilentlyContinue | Where-Object {$_.Source -notlike '*\Microsoft\WindowsApps\*'} | Select-Object -First 1
  if ($candidate) {return $candidate.Source}
 }
 # 5. Common Windows Python / Conda / uv install locations (newest first)
 $patterns=@(
  (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python3*\pythonw.exe'),
  (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python3*\python.exe'),
  (Join-Path $env:USERPROFILE 'anaconda3\pythonw.exe'),
  (Join-Path $env:USERPROFILE 'miniconda3\pythonw.exe'),
  'C:\ProgramData\anaconda3\pythonw.exe',
  'C:\ProgramData\miniconda3\pythonw.exe',
  'C:\Python3*\pythonw.exe',
  'C:\Python3*\python.exe',
  (Join-Path $env:LOCALAPPDATA 'uv\python\*\pythonw.exe'),
  (Join-Path $env:LOCALAPPDATA 'uv\python\*\python.exe')
 )
 foreach ($pat in $patterns) {
  try {
   $hit=Get-ChildItem -Path $pat -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1
   if ($hit -and (Test-Path -LiteralPath $hit.FullName)) {return $hit.FullName}
  } catch {}
 }
 return $null
}
function Resolve-MonitorLanguage([string]$requested,[string]$systemLanguage) {
 if ($requested -and $requested -ne 'auto') {return $(if ($requested -like 'zh*') {'zh-CN'} else {'en-US'})}
 return $(if ($systemLanguage -like 'zh*') {'zh-CN'} else {'en-US'})
}

function Get-MonitorLifecycleAction([bool]$codexPresent,[bool]$overlayRunning,[bool]$stopping) {
 if ($stopping) {return 'exit'}
 if ($codexPresent -and -not $overlayRunning) {return 'start'}
 if (-not $codexPresent -and $overlayRunning) {return 'stop'}
 return 'wait'
}
function Get-CodexWindowProcess {
 Get-Process -Name ChatGPT,Codex -ErrorAction SilentlyContinue |
  Where-Object {$_.MainWindowHandle -ne 0 -and $_.Path -match 'OpenAI[.\\].*Codex|OpenAI.Codex|[\\/]Codex[\\/]'} |
  Select-Object -First 1
}
function Get-MonitorReaderAction([bool]$running,[bool]$exited,[double]$nowMs,[double]$startedMs,[double]$heartbeatMs,[double]$retryAtMs) {
 if ($nowMs -lt $retryAtMs) {return 'wait'}
 if (-not $running) {return 'start'}
 if ($exited) {return 'restart'}
 if ($heartbeatMs -ge $startedMs) {
  if ($nowMs-$heartbeatMs -gt 20000) {return 'restart'}
 } elseif ($nowMs-$startedMs -gt 45000) {return 'restart'}
 return 'wait'
}
function Get-MonitorReaderRetrySeconds([int]$failures) {
 return [Math]::Min(30,[Math]::Pow(2,[Math]::Min(5,[Math]::Max(1,$failures))))
}
function Get-MonitorAutoStartCommand {
 $appDir=$PSScriptRoot
 $dataDir=if ($runtime) {$runtime} else {Join-Path (Split-Path -Parent $appDir) 'data'}
 $localSettings=@{python=$null;language='auto'}
 $cfgPath=Join-Path $dataDir 'settings.json'
 if (Test-Path -LiteralPath $cfgPath) {
  try {
   $data=Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
   if ($null -ne $data.python) {$localSettings.python=$data.python}
  } catch {}
 }
 $pythonw=$null
 if ($localSettings.python -and (Test-Path -LiteralPath $localSettings.python)) {
  if ((Split-Path $localSettings.python -Leaf) -ieq 'pythonw.exe') {
   $pythonw=$localSettings.python
  } else {
   $sibling=Join-Path (Split-Path $localSettings.python) 'pythonw.exe'
   if (Test-Path -LiteralPath $sibling) {$pythonw=$sibling}
  }
 }
 if (-not $pythonw) {
  $found=Find-MonitorPython $localSettings
  if ($found) {
   if ((Split-Path $found -Leaf) -ieq 'pythonw.exe') {
    $pythonw=$found
   } else {
    $sibling=Join-Path (Split-Path $found) 'pythonw.exe'
    if (Test-Path -LiteralPath $sibling) {$pythonw=$sibling}
   }
  }
 }
 $pyWatcher=Join-Path $appDir 'watcher.pyw'
 if ($pythonw -and (Test-Path -LiteralPath $pyWatcher)) {
  return ('"{0}" "{1}"' -f $pythonw,$pyWatcher)
 }
 $psWatcher=Join-Path $appDir 'Watch-Codex.ps1'
 $psExe=Join-Path $PSHOME 'powershell.exe'
 return ('"{0}" -NoLogo -NoProfile -NonInteractive -STA -ExecutionPolicy RemoteSigned -File "{1}"' -f $psExe,$psWatcher)
}
function Get-MonitorAutoStartEnabled {
 $regPath='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
 try {
  $val=(Get-ItemProperty -Path $regPath -Name 'CodexContextMonitor' -ErrorAction SilentlyContinue).CodexContextMonitor
  return (-not [string]::IsNullOrWhiteSpace([string]$val) -and ([string]$val -match 'CodexContextMonitor'))
 } catch {
  return $false
 }
}
function Set-MonitorAutoStart([bool]$enable) {
 $regPath='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
 if ($enable) {
  if (-not (Test-Path -LiteralPath $regPath)) {New-Item -Path $regPath -Force | Out-Null}
  $cmd=Get-MonitorAutoStartCommand
  Set-ItemProperty -Path $regPath -Name 'CodexContextMonitor' -Value $cmd -Type String
 } else {
  Remove-ItemProperty -Path $regPath -Name 'CodexContextMonitor' -ErrorAction SilentlyContinue
 }
}
