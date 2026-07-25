# Thin wrapper so older docs/tools that call the .ps1 still work.
# Prefer firewall-allow.cmd (no PowerShell window).
$ErrorActionPreference = 'Stop'
$cmd = Join-Path $PSScriptRoot 'firewall-allow.cmd'
if (-not (Test-Path -LiteralPath $cmd)) {
    Write-Error "Missing firewall-allow.cmd next to this script."
    exit 1
}
$p = Start-Process -FilePath $cmd -Wait -PassThru -WindowStyle Hidden
exit $p.ExitCode
