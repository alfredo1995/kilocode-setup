#Requires -Version 5.1
param([string]$FilesystemRoot, [string]$WorktreeRepository)
$ErrorActionPreference = 'Stop'
$opts = @{}
if ($FilesystemRoot) { $opts.FilesystemRoot = $FilesystemRoot }
if ($WorktreeRepository) { $opts.WorktreeRepository = $WorktreeRepository }
& (Join-Path $PSScriptRoot 'install.ps1') @opts
exit $LASTEXITCODE
