#Requires -Version 5.1
# install-kilo.ps1 — Instalacao e configuracao do VS Code e extensao Kilo Code (v2.0)

param([string]$PowerShellPath)
$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "setup-common.ps1")
if (-not $PowerShellPath) { $PowerShellPath = Get-KiloPwsh }
if (-not $PowerShellPath) { throw "PowerShell 7 required." }
$ProgressPreference = "SilentlyContinue"

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::InputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Strip-JsonComments {
    param([string]$Json)
    $pattern = '("(?:\\.|[^"\\])*")|//[^\r\n]*|/\*[\s\S]*?\*/'
    return [regex]::Replace($Json, $pattern, { param($m) if ($m.Groups[1].Success) { $m.Groups[1].Value } else { "" } })
}

function Refresh-Path {
    $machine = [System.Environment]::GetEnvironmentVariable("Path", "Machine")
    $user = [System.Environment]::GetEnvironmentVariable("Path", "User")
    $env:PATH = ($machine, $user | Where-Object { $_ }) -join ";"
}

function Invoke-Safe {
    param([ScriptBlock]$ScriptBlock, [string]$StepName)
    try {
        Write-Host "  [INSTALANDO] $StepName..." -ForegroundColor Yellow
        & $ScriptBlock
        Write-Host "  [OK] $StepName concluido." -ForegroundColor Green
    }
    catch {
        Write-Host ("  [ERRO] Falha em {0}: {1}" -f $StepName, $_.Exception.Message) -ForegroundColor Red
        throw
    }
}

Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  KILO CODE VS CODE EXTENSION INSTALL" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

# 1. Instalar VS Code se necessario
Invoke-Safe -StepName "Verificar/instalar VS Code" -ScriptBlock {
    if (-not (Get-Command code -ErrorAction SilentlyContinue)) {
        if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
            throw "winget nao encontrado para instalar o Visual Studio Code."
        }
        $proc = Start-Process -FilePath "winget" -ArgumentList @("install", "--id", "Microsoft.VisualStudioCode", "-e", "--silent", "--accept-package-agreements", "--accept-source-agreements") -Wait -PassThru -NoNewWindow
        if ($proc.ExitCode -ne 0 -and $proc.ExitCode -ne -1978335189) {
            throw "winget retornou codigo $($proc.ExitCode)."
        }
        Refresh-Path
    } else {
        Write-Host "    VS Code ja instalado: $(& code --version 2>$null | Select-Object -First 1)"
    }
}

# 2. Instalar extensao kilocode.kilo-code
Invoke-Safe -StepName "Verificar/instalar extensao Kilo Code" -ScriptBlock {
    $extList = @(& code --list-extensions 2>$null)
    if ($LASTEXITCODE -ne 0) { throw "VS Code CLI could not list extensions." }
    if ($extList -notcontains "kilocode.kilo-code") {
        & code --install-extension kilocode.kilo-code --force 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "Falha ao instalar extensao kilocode.kilo-code (exit $LASTEXITCODE)."
        }
        Write-Host "    Extensao kilocode.kilo-code instalada."
    } else {
        Write-Host "    Extensao kilocode.kilo-code ja instalada."
    }
}

# 3. Configurar settings.json do VS Code usando Add-Member (compativel com PS 5.1) + backup
Invoke-Safe -StepName "Configurar settings.json do VS Code" -ScriptBlock {
    $settingsPath = Join-Path $env:APPDATA "Code\User\settings.json"
    $settingsDir = Split-Path -Parent $settingsPath
    if (-not (Test-Path -LiteralPath $settingsDir)) {
        New-Item -ItemType Directory -Path $settingsDir -Force | Out-Null
    }

    $existing = if (Test-Path -LiteralPath $settingsPath) { Read-KiloJson $settingsPath } else { New-Object PSCustomObject }
    # The previous installer explicitly disabled this feature and forced headless mode.
    foreach ($entry in @{
        "kilo-code.new.browserAutomation.enabled" = $true
        "kilo-code.new.browserAutomation.useSystemChrome" = $true
        "kilo-code.new.browserAutomation.headless" = $false
        "terminal.integrated.defaultProfile.windows" = "Kilo PowerShell 7"
    }.GetEnumerator()) { Set-KiloProperty $existing $entry.Key $entry.Value }
    $profiles = $existing.'terminal.integrated.profiles.windows'
    if (-not $profiles) { $profiles = New-Object PSCustomObject }
    Set-KiloProperty $profiles 'Kilo PowerShell 7' ([pscustomobject]@{ path = $PowerShellPath; args = @('-NoLogo') })
    Set-KiloProperty $existing 'terminal.integrated.profiles.windows' $profiles
    # VS Code automation profile is separate from the interactive profile.
    Set-KiloProperty $existing 'terminal.integrated.automationProfile.windows' ([pscustomobject]@{ path = $PowerShellPath; args = @('-NoLogo','-NoProfile') })
    if (-not $existing.PSObject.Properties['kilo-code.new.agentManager.worktreePool']) {
        Set-KiloProperty $existing 'kilo-code.new.agentManager.worktreePool' $true
    }
    Write-KiloFile $settingsPath ($existing | ConvertTo-Json -Depth 100)
    Write-Host "    settings.json merged. Restart VS Code to reload the environment."
}
