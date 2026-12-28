#Requires -Version 5.1
param([Parameter(Mandatory=$true)][string]$Repository)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $Repository).Path
$actual = & git -C $root rev-parse --show-toplevel
if ($LASTEXITCODE -ne 0 -or [IO.Path]::GetFullPath($actual) -ne [IO.Path]::GetFullPath($root)) {
    throw 'Supply the actual Git repository root.'
}
$dir = Join-Path $root '.kilo'
foreach ($name in @('setup-script.ps1','setup-script.cmd','setup-script.bat')) {
    if (Test-Path -LiteralPath (Join-Path $dir $name)) {
        Write-Host 'Existing worktree setup retained; verify it in Agent Manager.'; return
    }
}
if (-not (Test-Path -LiteralPath (Join-Path $root 'pnpm-lock.yaml'))) {
    throw 'No pnpm lockfile; configure a project-specific setup script instead.'
}
New-Item -ItemType Directory -Path $dir -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'worktree-setup.cmd') -Destination (Join-Path $dir 'setup-script.cmd')
Write-Host 'Worktree setup created. Review and commit it to the project before creating new worktrees.'
