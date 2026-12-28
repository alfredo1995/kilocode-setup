#Requires -Version 5.1
param([ValidateSet("repo-to-local","local-to-repo","both")][string]$Direction = "repo-to-local")
$ErrorActionPreference = "Stop"
if ($Direction -ne "repo-to-local") {
    throw "Raw local configuration export is disabled: it may contain secrets. Export reviewed, sanitized templates manually."
}
& (Join-Path $PSScriptRoot "update.ps1")
exit $LASTEXITCODE
