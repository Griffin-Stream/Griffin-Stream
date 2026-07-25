# Thin wrapper so older docs/tools that call the .ps1 still work.
# Prefer firewall-remove.cmd (no PowerShell window).
$ErrorActionPreference = 'SilentlyContinue'
$cmd = Join-Path $PSScriptRoot 'firewall-remove.cmd'
if (-not (Test-Path -LiteralPath $cmd)) {
    Write-Host "No firewall-remove.cmd found."
    exit 0
}
$p = Start-Process -FilePath $cmd -Wait -PassThru -WindowStyle Hidden
exit $p.ExitCode
