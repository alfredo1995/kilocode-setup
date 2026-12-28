# Shared by installer, repair and doctor. Compatible with Windows PowerShell 5.1.
function Read-KiloJson([string]$Path) {
    $raw = [IO.File]::ReadAllText($Path)
    # Preserve quoted strings, including URLs and commas inside strings.
    $clean = [regex]::Replace($raw, '("(?:\\.|[^"\\])*")|//[^\r\n]*|/\*[\s\S]*?\*/', {
        param($m) if ($m.Groups[1].Success) { $m.Groups[1].Value } else { '' }
    })
    $clean = [regex]::Replace($clean, '("(?:\\.|[^"\\])*")|,\s*(?=[}\]])', {
        param($m) if ($m.Groups[1].Success) { $m.Groups[1].Value } else { '' }
    })
    try { $obj = $clean | ConvertFrom-Json -ErrorAction Stop; if ($obj -isnot [pscustomobject]) { throw "Expected an object" }; return $obj }
    catch { throw "Invalid JSON configuration: $Path (contents suppressed)." }
}
function Set-KiloProperty($Object, [string]$Name, $Value) {
    $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
}
function Merge-KiloDefaults($Existing, $Defaults) {
    foreach ($p in $Defaults.PSObject.Properties) {
        $old = $Existing.PSObject.Properties[$p.Name]
        if ($null -eq $old) { Set-KiloProperty $Existing $p.Name $p.Value }
        elseif ($old.Value -is [pscustomobject] -and $p.Value -is [pscustomobject]) {
            Merge-KiloDefaults $old.Value $p.Value
        }
    }
}
function Write-KiloFile([string]$Path, [string]$Content) {
    if ((Test-Path -LiteralPath $Path) -and [IO.File]::ReadAllText($Path) -ceq $Content) { return }
    New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force | Out-Null
    $tmp = "$Path.tmp-$([guid]::NewGuid().ToString('N'))"
    try {
        [IO.File]::WriteAllText($tmp, $Content, (New-Object System.Text.UTF8Encoding($false)))
        if (Test-Path -LiteralPath $Path) {
            # Local backup only; never publish these files.
            [IO.File]::Replace($tmp, $Path, "$Path.bak-$([guid]::NewGuid().ToString('N'))")
        } else { [IO.File]::Move($tmp, $Path) }
    } finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force } }
}
function Get-KiloPwsh {
    $cmd = Get-Command pwsh.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    $candidate = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
    if (Test-Path -LiteralPath $candidate) { return $candidate }
    return $null
}
function Refresh-KiloPath {
    $paths = @($env:PATH, [Environment]::GetEnvironmentVariable('Path','Machine'), [Environment]::GetEnvironmentVariable('Path','User'))
    $env:PATH = (($paths -join ';') -split ';' | Where-Object { $_ } | Select-Object -Unique) -join ';'
}
function Get-KiloCredential([string]$Name) {
    foreach ($scope in @('Process','User','Machine')) {
        $value = [Environment]::GetEnvironmentVariable($Name,$scope)
        if (-not [string]::IsNullOrWhiteSpace($value)) { return $value }
    }
    return $null
}
function Set-KiloManagedRules([string]$Path, [string]$Rules) {
    $start = '<!-- KILO-SETUP:BEGIN -->'; $end = '<!-- KILO-SETUP:END -->'
    $old = if (Test-Path -LiteralPath $Path) { [IO.File]::ReadAllText($Path) } else { '' }
    $block = "$start`n$($Rules.Trim())`n$end"
    $pattern = '(?s)' + [regex]::Escape($start) + '.*?' + [regex]::Escape($end)
    if ($old -match $pattern) {
        $next = [regex]::Replace($old, $pattern, { param($m) $block })
    } else { $next = $old.TrimEnd() + "`n`n" + $block + "`n" }
    Write-KiloFile $Path $next
}
function Set-KiloConfiguration([string]$Path, [string]$Template, [string]$FilesystemRoot, [string]$Shell) {
    $defaults = Read-KiloJson $Template
    $existing = if (Test-Path -LiteralPath $Path) { Read-KiloJson $Path } else { New-Object PSCustomObject }
    # Use the explicit root only on fresh config or when requested by the caller.
    $hadFilesystem = $existing.mcp -and $existing.mcp.filesystem
    Merge-KiloDefaults $existing $defaults
    if ($FilesystemRoot -or -not $hadFilesystem) {
        if (-not $FilesystemRoot) { $FilesystemRoot = $env:USERPROFILE }
        if (-not (Test-Path -LiteralPath $FilesystemRoot -PathType Container)) { throw 'Filesystem root does not exist.' }
        $cmds = @($existing.mcp.filesystem.command)
        if ($cmds -contains '@modelcontextprotocol/server-filesystem') {
            $idx = [array]::IndexOf($cmds, '@modelcontextprotocol/server-filesystem')
            $existing.mcp.filesystem.command = @($cmds[0..$idx]) + @($FilesystemRoot)
        }
    }
    if ($Shell) { Set-KiloProperty $existing 'shell' $Shell }
    $statePath = Join-Path (Split-Path -Parent $Path) 'setup-mcp-state.json'
    $state = if (Test-Path -LiteralPath $statePath) { Read-KiloJson $statePath } else { New-Object PSCustomObject }
    # Repair legacy entries only; custom servers and explicit disabled states are preserved.
    foreach ($name in @('github','web-search','postgres','google-drive')) {
        $cfg = $existing.mcp.$name
        if (-not $cfg -or $cfg.type -ne 'local') { continue }
        $cmd = @($cfg.command)
        if ($name -eq 'github' -and $cmd -contains '@modelcontextprotocol/server-github') {
            # Server expects GITHUB_PERSONAL_ACCESS_TOKEN, not GITHUB_TOKEN.
            if (-not $cfg.environment) { Set-KiloProperty $cfg 'environment' (New-Object PSCustomObject) }
            # Store a reference to the inherited value, never the value itself.
            if (-not $cfg.environment.PSObject.Properties['GITHUB_PERSONAL_ACCESS_TOKEN']) {
                if ((Get-KiloCredential 'GITHUB_PERSONAL_ACCESS_TOKEN') -or (Get-KiloCredential 'GITHUB_TOKEN')) {
                    $var = if (Get-KiloCredential 'GITHUB_PERSONAL_ACCESS_TOKEN') { 'GITHUB_PERSONAL_ACCESS_TOKEN' } else { 'GITHUB_TOKEN' }
                    Set-KiloProperty $cfg.environment 'GITHUB_PERSONAL_ACCESS_TOKEN' "{env:$var}"
                    if ($state.$name -eq 'missing-credential') {
                        Set-KiloProperty $cfg 'enabled' $true
                        $state.PSObject.Properties.Remove($name)
                    }
                } elseif ($cfg.enabled) {
                    Set-KiloProperty $state $name 'missing-credential'
                    Set-KiloProperty $cfg 'enabled' $false
                }
            }
        }
        if ($name -eq 'web-search' -and $cmd -contains '@modelcontextprotocol/server-brave-search' -and -not $cfg.environment.BRAVE_API_KEY) {
            if (Get-KiloCredential 'BRAVE_API_KEY') {
                if (-not $cfg.environment) { Set-KiloProperty $cfg 'environment' (New-Object PSCustomObject) }
                Set-KiloProperty $cfg.environment 'BRAVE_API_KEY' '{env:BRAVE_API_KEY}'
                if ($state.$name -eq 'missing-credential') {
                    Set-KiloProperty $cfg 'enabled' $true
                    $state.PSObject.Properties.Remove($name)
                }
            } elseif ($cfg.enabled) {
                Set-KiloProperty $state $name 'missing-credential'
                Set-KiloProperty $cfg 'enabled' $false
            }
        }
        if ($name -eq 'postgres' -and $cmd[-1] -eq '@modelcontextprotocol/server-postgres') {
            # Legacy server requires a connection URI as an argument; do not put credentials on command lines.
            Set-KiloProperty $cfg 'enabled' $false
        }
        if ($name -eq 'google-drive' -and $cmd[-1] -eq '@modelcontextprotocol/server-gdrive' -and -not $cfg.environment) {
            # Legacy config supplies neither an OAuth configuration nor tokens.
            Set-KiloProperty $cfg 'enabled' $false
        }
    }
    Write-KiloFile $Path ($existing | ConvertTo-Json -Depth 100)
    Write-KiloFile $statePath ($state | ConvertTo-Json -Depth 10)
}
