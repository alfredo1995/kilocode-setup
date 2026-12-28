#Requires -Version 5.1
# doctor.ps1 — Diagnostico real da configuracao global do Kilo Code (v2.0)
# Inclui handshake JSON-RPC MCP (initialize + tools/list) com timeout e kill seguro

param(
    [switch]$SkipMcpHandshake,
    [int]$McpTimeoutSeconds = 120,
    [switch]$SkipVSCode
)

$ErrorActionPreference = "Continue"
. (Join-Path $PSScriptRoot "setup-common.ps1")
$ProgressPreference = "SilentlyContinue"

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::InputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$KILO_GLOBAL_DIR = Join-Path $env:USERPROFILE ".config\kilo"
$issues = New-Object System.Collections.Generic.List[string]

function Strip-JsonComments {
    param([string]$Json)
    $pattern = '("(?:\\.|[^"\\])*")|//[^\r\n]*|/\*[\s\S]*?\*/'
    return [regex]::Replace($Json, $pattern, { param($m) if ($m.Groups[1].Success) { $m.Groups[1].Value } else { "" } })
}

function Test-Component {
    param([string]$Name, [bool]$Ok, [string]$Detail, [string]$Fix, [switch]$Optional)
    if ($Ok) {
        Write-Host "  [OK] $Name" -ForegroundColor Green
        if ($Detail) { Write-Host "       $Detail" -ForegroundColor DarkGray }
    } elseif ($Optional) {
        Write-Host "  [OPCIONAL] $Name" -ForegroundColor Yellow
        if ($Detail) { Write-Host "       $Detail" -ForegroundColor DarkGray }
    } else {
        Write-Host "  [FALHA] $Name" -ForegroundColor Red
        if ($Detail) { Write-Host "       $Detail" -ForegroundColor DarkGray }
        if ($Fix) { Write-Host "       Correcao: $Fix" -ForegroundColor Yellow }
        $issues.Add($Name) | Out-Null
    }
}

function Test-McpStdioHandshake {
    param([string[]]$CommandParts, $EnvironmentConfig, [int]$TimeoutSeconds = 120)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $CommandParts[0]
    if ($CommandParts.Count -gt 1) {
        $psi.Arguments = ($CommandParts[1..($CommandParts.Count - 1)] | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join " "
    }
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    $proc = $null
    try {
        foreach ($p in $EnvironmentConfig.PSObject.Properties) {
            $value = [string]$p.Value
            if ($value -match '^\{env:([A-Za-z_][A-Za-z0-9_]*)\}$') {
                $value = Get-KiloCredential $Matches[1]
                if (-not $value) { return @{ Ok = $false; Tools = -1; Error = 'Missing environment variable' } }
            }
            $psi.EnvironmentVariables[$p.Name] = $value
        }
        $proc = [System.Diagnostics.Process]::Start($psi)
        # Drain stderr concurrently (do not print it: servers may include secrets).
        $stderrTask = $proc.StandardError.ReadToEndAsync()
        $initMsg = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"kilo-doctor","version":"2.0"}}}'
        $notifMsg = '{"jsonrpc":"2.0","method":"notifications/initialized"}'
        $listMsg = '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}'

        $proc.StandardInput.WriteLine($initMsg)
        $proc.StandardInput.Flush()

        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        $initOk = $false
        $toolCount = -1

        $task = $proc.StandardOutput.ReadLineAsync()
        while ((Get-Date) -lt $deadline) {
            # Keep the same pending read until it completes. No overlapping async reads.
            if (-not $task.Wait(250)) {
                if ($proc.HasExited) { break }
                continue
            }
            $line = $task.Result
            if ($null -eq $line) { break }
            $obj = $null
            try { $obj = $line | ConvertFrom-Json -ErrorAction Stop } catch {}
            if ($obj -and $obj.id -eq 1 -and $obj.result -and -not $obj.error) {
                $initOk = $true
                $proc.StandardInput.WriteLine($notifMsg)
                $proc.StandardInput.WriteLine($listMsg)
                $proc.StandardInput.Flush()
            } elseif ($initOk -and $obj -and $obj.id -eq 2) {
                if ($obj.error -or -not $obj.result -or -not $obj.result.PSObject.Properties['tools']) { break }
                $toolCount = @($obj.result.tools | Where-Object { $_ }).Count
                break
            }
            $task = $proc.StandardOutput.ReadLineAsync()
        }
        return @{ Ok = ($initOk -and $toolCount -gt 0); Tools = $toolCount }
    }
    catch {
        return @{ Ok = $false; Tools = -1; Error = 'Server could not start or complete handshake' }
    }
    finally {
        if ($proc -and -not $proc.HasExited) {
            try {
                # Encerrar arvore de processos (evita npx/node zumbis no Windows)
                if (Get-Command taskkill.exe -ErrorAction SilentlyContinue) {
                    & taskkill.exe /PID $proc.Id /T /F 2>$null | Out-Null
                    if ($LASTEXITCODE -ne 0 -and -not $proc.HasExited) { $proc.Kill() }
                } else { $proc.Kill() }
            } catch {
                try { $proc.Kill() } catch {}
            }
        }
        if ($proc) { $proc.Dispose() }
    }
}

Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  KILO CODE DOCTOR 2.0" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

# 1. Diretorio global
Test-Component -Name "Diretorio global Kilo" -Ok (Test-Path -LiteralPath $KILO_GLOBAL_DIR) -Detail $KILO_GLOBAL_DIR -Fix "Execute install.ps1"

# 2. kilo.jsonc (suporta comentarios JSONC)
$kiloPath = Join-Path $KILO_GLOBAL_DIR "kilo.jsonc"
$kiloObj = $null
if (Test-Path -LiteralPath $kiloPath) {
    try {
        $raw = [System.IO.File]::ReadAllText($kiloPath, [System.Text.Encoding]::UTF8)
        $kiloObj = Read-KiloJson $kiloPath
        $mcpNames = @($kiloObj.mcp.PSObject.Properties | ForEach-Object { $_.Name })
        Test-Component -Name "kilo.jsonc" -Ok $true -Detail ("Modelo: {0} | {1} MCPs" -f $kiloObj.model, $mcpNames.Count)
    } catch {
        Test-Component -Name "kilo.jsonc" -Ok $false -Detail "Invalid JSONC (details suppressed)" -Fix "Corrigir kilo.jsonc"
    }
} else {
    Test-Component -Name "kilo.jsonc" -Ok $false -Detail "Arquivo nao encontrado" -Fix "Execute install.ps1"
}

# 3. model-selection.jsonc
$msPath = Join-Path $KILO_GLOBAL_DIR "model-selection.jsonc"
$msOk = $false
if (Test-Path -LiteralPath $msPath) {
    try {
        $msRaw = [System.IO.File]::ReadAllText($msPath, [System.Text.Encoding]::UTF8)
        $null = (Strip-JsonComments $msRaw) | ConvertFrom-Json
        $msOk = $true
    } catch {}
}
Test-Component -Name "model-selection.jsonc" -Ok $msOk -Detail "Selecao dinamica de modelos gratuitos" -Fix "Execute update.ps1"

# 4. Agentes e comandos
$agentDir = Join-Path $KILO_GLOBAL_DIR "agent"
$agentCount = if (Test-Path -LiteralPath $agentDir) { @(Get-ChildItem -LiteralPath $agentDir -Filter "*.md" -File).Count } else { 0 }
Test-Component -Name "Agentes especializados" -Ok ($agentCount -ge 20) -Detail "$agentCount de 20 agentes" -Fix "Execute update.ps1"

$cmdDir = Join-Path $KILO_GLOBAL_DIR "command"
$cmdCount = if (Test-Path -LiteralPath $cmdDir) { @(Get-ChildItem -LiteralPath $cmdDir -Filter "*.md" -File).Count } else { 0 }
Test-Component -Name "Comandos globais" -Ok ($cmdCount -ge 6) -Detail "$cmdCount comandos" -Fix "Execute update.ps1"

$rules = Join-Path $KILO_GLOBAL_DIR "AGENTS.md"
Test-Component -Name "Global AGENTS.md" -Ok ((Test-Path -LiteralPath $rules) -and ([IO.File]::ReadAllText($rules).Contains("KILO-SETUP:BEGIN"))) -Fix "Execute install.ps1"
$pwsh = Get-KiloPwsh
$shellOk = $false
if ($pwsh) {
    & $pwsh -NoProfile -Command 'if ($PSVersionTable.PSVersion.Major -lt 7) { exit 1 }; Write-Output "shell" && Write-Output "pipeline"'
    $shellOk = $LASTEXITCODE -eq 0
}
Test-Component -Name "PowerShell 7 + &&" -Ok $shellOk -Fix "Install PowerShell 7"
$nativePnpmOk = $false
if ($pwsh) {
    & $pwsh -NoProfile -Command 'try { pnpm --version; exit $LASTEXITCODE } catch { exit 1 }'
    $nativePnpmOk = $LASTEXITCODE -eq 0
}
Test-Component -Name "pnpm in PowerShell 7" -Ok $nativePnpmOk -Fix "Repair PNPM and effective script policy"
Test-Component -Name "Kilo shell config" -Ok ([bool]($pwsh -and $kiloObj.shell -eq $pwsh)) -Fix "Execute install.ps1"
$policy = Get-ExecutionPolicy
Test-Component -Name "Execution Policy" -Ok ($policy -in @("RemoteSigned","AllSigned","Unrestricted","Bypass")) -Detail "$policy" -Fix "Check CurrentUser and Group Policy"
$chrome = @("$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe", "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe") | Where-Object { Test-Path -LiteralPath $_ }
Test-Component -Name "System Chrome" -Ok ([bool]$chrome) -Fix "Install Google Chrome"
if ($chrome) {
    $chromeOk = $false
    $temporaryProfile = Join-Path $env:TEMP ("kilo-chrome-test-" + [guid]::NewGuid().ToString("N"))
    $browser = $null
    try {
        $b = New-Object System.Diagnostics.ProcessStartInfo
        $b.FileName = @($chrome)[0]
        $b.Arguments = '--headless --disable-gpu --no-first-run --no-default-browser-check --user-data-dir="' + $temporaryProfile + '" --dump-dom "data:text/html,<title>KiloDoctor</title>"'
        $b.UseShellExecute = $false; $b.RedirectStandardOutput = $true; $b.RedirectStandardError = $true; $b.CreateNoWindow = $true
        $browser = [System.Diagnostics.Process]::Start($b)
        $out = $browser.StandardOutput.ReadToEndAsync(); $err = $browser.StandardError.ReadToEndAsync()
        if ($browser.WaitForExit(30000)) { $chromeOk = ($browser.ExitCode -eq 0 -and $out.Result -match 'KiloDoctor') }
    } catch {} finally {
        if ($browser -and -not $browser.HasExited) {
            try { & taskkill.exe /PID $browser.Id /T /F 2>$null | Out-Null } catch {}
        }
        if ($browser) { $browser.Dispose() }
        Remove-Item -LiteralPath $temporaryProfile -Recurse -Force -ErrorAction SilentlyContinue
    }
    Test-Component -Name "Chrome smoke test (isolated profile)" -Ok $chromeOk -Fix "Verify Chrome can launch; real agent session still requires validation."
}

# 5. Ferramentas CLI
foreach ($tool in @(
    @{ Name = "node"; Opt = $false; Fix = "Instalar Node.js LTS" },
    @{ Name = "npm.cmd"; Opt = $false; Fix = "Instalar Node.js" },
    @{ Name = "npx.cmd"; Opt = $false; Fix = "Instalar Node.js" },
    @{ Name = "pnpm.cmd"; Opt = $false; Fix = "Install pnpm" },
    @{ Name = "git"; Opt = $false; Fix = "Instalar Git" },
    @{ Name = "gh"; Opt = $true; Fix = "Instalar GitHub CLI" },
    @{ Name = "python"; Opt = $true; Fix = "Instalar Python 3" },
    @{ Name = "wrangler"; Opt = $true; Fix = "npm install -g wrangler" },
    @{ Name = "code"; Opt = [bool]$SkipVSCode; Fix = "Instalar VS Code" }
)) {
    $cmd = Get-Command $tool.Name -ErrorAction SilentlyContinue
    if ($cmd) {
        $ok = $false; $ver = ''
        try {
            $ver = (& $tool.Name --version 2>$null | Select-Object -First 1)
            $ok = ($LASTEXITCODE -eq 0 -and [bool]$ver)
        } catch {}
        Test-Component -Name "CLI: $($tool.Name)" -Ok $ok -Optional:$tool.Opt -Detail "$ver" -Fix $tool.Fix
    } else {
        Test-Component -Name "CLI: $($tool.Name)" -Ok $false -Optional:$tool.Opt -Detail "Nao encontrado no PATH" -Fix $tool.Fix
    }
}

# 6. Extensao Kilo Code
$extOk = $false
if (Get-Command code -ErrorAction SilentlyContinue) {
    $extList = @(& code --list-extensions 2>$null)
    $extOk = $extList -contains "kilocode.kilo-code"
}
if (-not $SkipVSCode) {
    Test-Component -Name "Extensao kilocode.kilo-code" -Ok $extOk -Fix "code --install-extension kilocode.kilo-code"
    $settings = $null
    try { $settings = Read-KiloJson (Join-Path $env:APPDATA "Code\User\settings.json") } catch {}
    Test-Component -Name "VS Code shell" -Ok ([bool]($settings.'terminal.integrated.defaultProfile.windows' -eq 'Kilo PowerShell 7' -and $settings.'terminal.integrated.profiles.windows'.'Kilo PowerShell 7'.path -eq $pwsh -and $settings.'terminal.integrated.automationProfile.windows'.path -eq $pwsh)) -Fix "Execute install-kilo.ps1"
    Test-Component -Name "Browser settings" -Ok ([bool]($settings.'kilo-code.new.browserAutomation.enabled' -and -not $settings.'kilo-code.new.browserAutomation.headless' -and $settings.'kilo-code.new.browserAutomation.useSystemChrome')) -Fix "Execute install-kilo.ps1"
}

# 7. MCPs (handshake real JSON-RPC com taskkill /T /F para evitar processos pendentes)
if ($kiloObj -and $kiloObj.mcp -and -not $SkipMcpHandshake) {
    Write-Host "`n  Validando handshake MCP (initialize + tools/list)..." -ForegroundColor Cyan
    foreach ($prop in $kiloObj.mcp.PSObject.Properties) {
        $name = $prop.Name
        $cfg = $prop.Value
        if (-not $cfg.enabled) {
            Test-Component -Name "MCP: $name" -Ok $false -Optional -Detail "Disabled / not tested; check credentials and enable explicitly."
            continue
        }
        $cmdParts = @($cfg.command)
        if ($cfg.type -ne 'local' -or $cmdParts.Count -eq 0) {
            Test-Component -Name "MCP: $name" -Ok $false -Optional -Detail "Remote or custom transport: not tested by local doctor."
            continue
        }
        $res = Test-McpStdioHandshake -CommandParts $cmdParts -EnvironmentConfig $cfg.environment -TimeoutSeconds $McpTimeoutSeconds
        if ($res.Ok) {
            $detail = if ($res.Tools -ge 0) { "Handshake OK ($($res.Tools) ferramentas)" } else { "Handshake OK" }
            Test-Component -Name "MCP: $name" -Ok $true -Detail $detail
        } else {
            $optMcp = $name -in @("github", "postgres", "google-drive", "web-search", "docker", "sqlite", "context7")
            Test-Component -Name "MCP: $name" -Ok $false -Optional:$optMcp -Detail "Handshake nao respondeu dentro de ${McpTimeoutSeconds}s (verifique credenciais/dependencia)"
        }
    }
}

Write-Host "`n========================================" -ForegroundColor Cyan
if ($issues.Count -eq 0) {
    Write-Host "  DIAGNOSTICO: CHECKS OBRIGATORIOS OK (optional/disabled/remote entries may remain unverified)" -ForegroundColor Green
} else {
    Write-Host "  DIAGNOSTICO: $($issues.Count) PROBLEMA(S) ENCONTRADO(S)" -ForegroundColor Red
}
Write-Host "========================================" -ForegroundColor Cyan
if ($issues.Count -gt 0) { exit 1 }
if ($SkipMcpHandshake -or $SkipVSCode) { exit 2 }
exit 0