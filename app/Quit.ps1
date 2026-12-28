$runtime = Join-Path (Split-Path -Parent $PSScriptRoot) 'data'
$env:TEMP = Join-Path $runtime 'temp'
$env:TMP = $env:TEMP
$env:PYTHONDONTWRITEBYTECODE = '1'
if (Test-Path -LiteralPath $runtime) {
    Set-Content -LiteralPath (Join-Path $runtime 'stop.request') -Value 'stop' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $runtime 'watcher-stop.request') -Value 'stop' -Encoding ASCII
}
