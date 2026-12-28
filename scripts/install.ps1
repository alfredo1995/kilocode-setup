#Requires -Version 5.1
# install.ps1 — Kilo Code Global Configuration Installation (v2.0)
# Instalacao completa e idempotente do ambiente Kilo Code no Windows 10/11 x64
# Requer: PowerShell 5.1+, acesso a internet (para downloads)
# Custo: R$ 0,00 (apenas ferramentas e modelos gratuitos)

param(
    [switch]$SkipDependencies,
    [switch]$SkipVSCode,
    [switch]$IncludeDocker,
    [string]$FilesystemRoot,
    [string]$WorktreeRepository,
    [switch]$SkipMcpHandshake
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "setup-common.ps1")
$ProgressPreference = "SilentlyContinue"

# UTF-8 seguro no PowerShell 5.1
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::InputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# Detectar diretorio raiz do pacote/repositorio de forma robusta
$SCRIPT_DIR = $PSScriptRoot
if (-not $SCRIPT_DIR -or -not (Test-Path -LiteralPath $SCRIPT_DIR)) {
    $SCRIPT_DIR = Split-Path -Parent $MyInvocation.MyCommand.Path
}
if (-not $SCRIPT_DIR -or -not (Test-Path -LiteralPath $SCRIPT_DIR)) {
    $SCRIPT_DIR = (Get-Location).Path
}

# Suporta execucao tanto dentro de scripts\ quanto na raiz do pacote
if (Test-Path -LiteralPath (Join-Path $SCRIPT_DIR "..\config\kilo.jsonc")) {
    $KILO_CONFIG_REPO = (Resolve-Path -LiteralPath (Join-Path $SCRIPT_DIR "..")).Path
} elseif (Test-Path -LiteralPath (Join-Path $SCRIPT_DIR "config\kilo.jsonc")) {
    $KILO_CONFIG_REPO = (Resolve-Path -LiteralPath $SCRIPT_DIR).Path
} else {
    throw "Nao foi possivel localizar a pasta 'config\kilo.jsonc' a partir de '$SCRIPT_DIR'."
}

$KILO_GLOBAL_DIR = Join-Path $env:USERPROFILE ".config\kilo"
$BACKUP_ROOT = Join-Path $KILO_GLOBAL_DIR "backups"
$LOG_FILE = Join-Path $env:TEMP ("kilo-install-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")

function Write-Utf8NoBom {
    param([string]$Path, [string]$Content)
    [System.IO.File]::WriteAllText($Path, $Content, $Utf8NoBom)
}

function Read-Utf8Text {
    param([string]$Path)
    return [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
}

function Strip-JsonComments {
    param([string]$Json)
    # Remove comentarios // e /* */ preservando strings
    $pattern = '("(?:\\.|[^"\\])*")|//[^\r\n]*|/\*[\s\S]*?\*/'
    return [regex]::Replace($Json, $pattern, { param($m) if ($m.Groups[1].Success) { $m.Groups[1].Value } else { "" } })
}

function Refresh-Path {
    Refresh-KiloPath
}

function Write-Log {
    param([string]$Message, [string]$Color = "Gray")
    $line = "[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $Message
    Write-Host $line -ForegroundColor $Color
    try { Add-Content -LiteralPath $LOG_FILE -Value $line -Encoding UTF8 } catch {}
}

function Invoke-Safe {
    param([ScriptBlock]$ScriptBlock, [string]$StepName, [switch]$Optional)
    try {
        Write-Log "[ETAPA] $StepName..." "Yellow"
        & $ScriptBlock
        Write-Log "[OK] $StepName concluido." "Green"
    }
    catch {
        $errMsg = $_.Exception.Message
        if ($Optional) {
            Write-Log "[AVISO] Falha opcional em $StepName`: $errMsg" "Yellow"
        } else {
            Write-Log "[ERRO] Falha em $StepName`: $errMsg" "Red"
            throw
        }
    }
}

function Install-WingetPackage {
    param([string]$PackageId, [string]$DisplayName)
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        throw "winget nao encontrado. Instale o App Installer na Microsoft Store ou instale $DisplayName manualmente."
    }
    Write-Log "  Instalando $DisplayName ($PackageId) via winget..." "Cyan"
    $proc = Start-Process -FilePath "winget" -ArgumentList @("install", "--id", $PackageId, "-e", "--source", "winget", "--silent", "--accept-package-agreements", "--accept-source-agreements") -Wait -PassThru -NoNewWindow
    # 0 = sucesso, -1978335189 = ja instalado
    if ($proc.ExitCode -ne 0 -and $proc.ExitCode -ne -1978335189) {
        throw "winget retornou codigo $($proc.ExitCode) ao instalar $DisplayName."
    }
    Refresh-Path
}

Write-Log "========================================" "Cyan"
Write-Log "  KILO CODE SETUP 2.0 - INSTALACAO" "Cyan"
Write-Log "  Origem: $KILO_CONFIG_REPO" "Cyan"
Write-Log "  Destino: $KILO_GLOBAL_DIR" "Cyan"
Write-Log "========================================" "Cyan"

# 1. Verificar PowerShell e arquitetura
Invoke-Safe -StepName "Verificar pre-requisitos" -ScriptBlock {
    $psVersion = $PSVersionTable.PSVersion
    if ($psVersion.Major -lt 5 -or ($psVersion.Major -eq 5 -and $psVersion.Minor -lt 1)) {
        throw "PowerShell 5.1 ou superior e necessario. Versao atual: $psVersion"
    }
    if (-not [Environment]::Is64BitOperatingSystem) {
        throw "Sistema operacional 64 bits (x64) e obrigatorio."
    }
    Write-Log "  PowerShell $($psVersion.Major).$($psVersion.Minor) | x64 OK"
}

# Configure only the current user's policy. Group Policy takes precedence.
Invoke-Safe -StepName "PowerShell 7 and execution policy" -ScriptBlock {
    $pwsh = Get-KiloPwsh
    if (-not $pwsh -and -not $SkipDependencies) {
        Install-WingetPackage "Microsoft.PowerShell" "PowerShell 7"
        Refresh-KiloPath
        $pwsh = Get-KiloPwsh
    }
    if (-not $pwsh) { throw "PowerShell 7 missing; install Microsoft.PowerShell and retry." }
    & $pwsh -NoProfile -Command 'if ($PSVersionTable.PSVersion.Major -lt 7) { exit 1 }; Write-Output "PowerShell 7 OK"'
    if ($LASTEXITCODE -ne 0) { throw "PowerShell 7 failed to start." }
    $userPolicy = Get-ExecutionPolicy -Scope CurrentUser
    if ($userPolicy -in @('Undefined','Restricted')) {
        Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force
    }
    # GUI bootstrap uses process-scoped Bypass; don't let it mask the actual policy.
    Remove-Item Env:PSExecutionPolicyPreference -ErrorAction SilentlyContinue
    & $pwsh -NoProfile -Command 'if ((Get-ExecutionPolicy) -notin @("RemoteSigned","AllSigned","Unrestricted","Bypass")) { exit 1 }'
    if ($LASTEXITCODE -ne 0) { throw "Effective execution policy blocks scripts; check Group Policy." }
}
$pwsh = Get-KiloPwsh

Invoke-Safe -StepName "Merge global configuration (preserve credentials)" -ScriptBlock {
    New-Item -ItemType Directory -Path $KILO_GLOBAL_DIR -Force | Out-Null
    Set-KiloConfiguration (Join-Path $KILO_GLOBAL_DIR "kilo.jsonc") (Join-Path $KILO_CONFIG_REPO "config\kilo.jsonc") $FilesystemRoot $pwsh
    Set-KiloManagedRules (Join-Path $KILO_GLOBAL_DIR "AGENTS.md") (Read-Utf8Text (Join-Path $KILO_CONFIG_REPO "config\AGENTS.md"))
    foreach ($name in @("model-selection.jsonc","GLOBAL_EXECUTION_PROTOCOL.md")) {
        $dest = Join-Path $KILO_GLOBAL_DIR $name
        if (-not (Test-Path -LiteralPath $dest)) { Write-KiloFile $dest (Read-Utf8Text (Join-Path $KILO_CONFIG_REPO "config\$name")) }
    }
    foreach ($folder in @("agent","command")) {
        Get-ChildItem -LiteralPath (Join-Path $KILO_CONFIG_REPO "config\$folder") -Filter "*.md" -File | ForEach-Object {
            $dest = Join-Path $KILO_GLOBAL_DIR (Join-Path $folder $_.Name)
            if (-not (Test-Path -LiteralPath $dest)) { Write-KiloFile $dest (Read-Utf8Text $_.FullName) }
        }
    }
}

# 5. Dependencias (Node.js, Git, GitHub CLI, Python, Wrangler, Docker opcional)
if (-not $SkipDependencies) {
    Invoke-Safe -StepName "Verificar/instalar Node.js LTS" -ScriptBlock {
        if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
            Install-WingetPackage -PackageId "OpenJS.NodeJS.LTS" -DisplayName "Node.js LTS"
        } else {
            Write-Log "  Node.js ja instalado: $(& node --version 2>$null)"
        }
        if (-not (Get-Command npm.cmd -ErrorAction SilentlyContinue)) {
            throw "npm nao encontrado no PATH apos verificar Node.js."
        }
    }

    Invoke-Safe -StepName "Verify/install pnpm and Chrome" -ScriptBlock {
        if (-not (Get-Command pnpm.cmd -ErrorAction SilentlyContinue)) {
            & npm.cmd install -g pnpm@9 --no-audit --no-fund
            if ($LASTEXITCODE -ne 0) { throw "pnpm installation failed." }
            Refresh-KiloPath
        }
        & pnpm.cmd --version
        if ($LASTEXITCODE -ne 0) { throw "pnpm is not operational." }
        $chrome = @("$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe", "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe") | Where-Object { Test-Path -LiteralPath $_ }
        if (-not $chrome) { Install-WingetPackage "Google.Chrome" "Google Chrome" }
    }

    Invoke-Safe -StepName "Verificar/instalar Git" -ScriptBlock {
        if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
            Install-WingetPackage -PackageId "Git.Git" -DisplayName "Git"
        } else {
            Write-Log "  Git ja instalado: $(& git --version 2>$null)"
        }
    }

    Invoke-Safe -StepName "Verificar/instalar GitHub CLI" -Optional -ScriptBlock {
        if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
            Install-WingetPackage -PackageId "GitHub.cli" -DisplayName "GitHub CLI"
        } else {
            Write-Log "  GitHub CLI ja instalado: $(& gh --version 2>$null | Select-Object -First 1)"
        }
    }

    Invoke-Safe -StepName "Verificar/instalar Python 3" -Optional -ScriptBlock {
        if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
            Install-WingetPackage -PackageId "Python.Python.3.12" -DisplayName "Python 3.12"
        } else {
            Write-Log "  Python ja instalado: $(& python --version 2>$null)"
        }
    }

    Invoke-Safe -StepName "Verificar/instalar Wrangler" -Optional -ScriptBlock {
        if (-not (Get-Command wrangler -ErrorAction SilentlyContinue)) {
            Write-Log "  Instalando wrangler globalmente via npm..."
            & npm.cmd install -g wrangler --no-audit --no-fund 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "npm install -g wrangler falhou (exit $LASTEXITCODE)." }
        } else {
            Write-Log "  Wrangler ja instalado: $(& wrangler --version 2>$null | Select-Object -First 1)"
        }
    }

    if ($IncludeDocker) {
        Invoke-Safe -StepName "Verificar/instalar Docker Desktop" -Optional -ScriptBlock {
            if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
                Install-WingetPackage -PackageId "Docker.DockerDesktop" -DisplayName "Docker Desktop"
            } else {
                Write-Log "  Docker ja instalado."
            }
        }
    }
}

# 6. Validar kilo.jsonc, agentes e comandos (sintaxe corrigida sem -Join em Select-Object)
Invoke-Safe -StepName "Validar configuracao MCP, agentes e comandos" -ScriptBlock {
    $kiloJsonc = (Strip-JsonComments (Read-Utf8Text (Join-Path $KILO_GLOBAL_DIR "kilo.jsonc"))) | ConvertFrom-Json
    $mcpNames = @($kiloJsonc.mcp.PSObject.Properties | ForEach-Object { $_.Name })
    Write-Log ("  MCP servers configurados ({0}): {1}" -f $mcpNames.Count, ($mcpNames -join ", "))

    $agentCount = @(Get-ChildItem -LiteralPath (Join-Path $KILO_GLOBAL_DIR "agent") -Filter "*.md" -File -ErrorAction SilentlyContinue).Count
    $commandCount = @(Get-ChildItem -LiteralPath (Join-Path $KILO_GLOBAL_DIR "command") -Filter "*.md" -File -ErrorAction SilentlyContinue).Count
    Write-Log "  $agentCount agentes especializados instalados."
    Write-Log "  $commandCount comandos globais instalados."
}

# 7. Criar template .env.example
Invoke-Safe -StepName "Criar template .env.example" -ScriptBlock {
    $envExample = @"
# Kilo Code Environment Variables
# Copie para .env.local e preencha suas credenciais localmente
# NUNCA commite credenciais reais no Git

GITHUB_TOKEN=
POSTGRES_CONNECTION_STRING=
GDRIVE_CREDENTIALS=
BRAVE_API_KEY=
"@
    if (-not (Test-Path -LiteralPath (Join-Path $KILO_GLOBAL_DIR ".env.example"))) { Write-Utf8NoBom (Join-Path $KILO_GLOBAL_DIR ".env.example") $envExample }
}

# Kilo discovers its global config without a profile. Keep existing profiles untouched.
if ($WorktreeRepository) {
    & (Join-Path $SCRIPT_DIR "configure-worktree.ps1") -Repository $WorktreeRepository
}

# 9. Instalar VS Code, extensao kilocode.kilo-code e settings.json via install-kilo.ps1
if (-not $SkipVSCode) {
    $installKilo = Join-Path $SCRIPT_DIR "install-kilo.ps1"
    if (Test-Path -LiteralPath $installKilo) {
        & $installKilo -PowerShellPath $pwsh
    } else {
        Invoke-Safe -StepName "Instalar VS Code e extensao Kilo Code" -Optional -ScriptBlock {
            if (-not (Get-Command code -ErrorAction SilentlyContinue)) {
                Install-WingetPackage -PackageId "Microsoft.VisualStudioCode" -DisplayName "Visual Studio Code"
            }
            $extList = @(& code --list-extensions 2>$null)
            if ($extList -notcontains "kilocode.kilo-code") {
                & code --install-extension kilocode.kilo-code --force 2>&1 | Out-Null
            }
        }
    }
}

# Diagnostics is a completion gate, run in a fresh shell without inherited Bypass.
$doctorArgs = @("-NoProfile", "-File", (Join-Path $SCRIPT_DIR "doctor.ps1"))
if ($SkipMcpHandshake) { $doctorArgs += "-SkipMcpHandshake" }
if ($SkipVSCode) { $doctorArgs += "-SkipVSCode" }
& $pwsh @doctorArgs
if ($LASTEXITCODE -notin @(0,2)) { throw "Installation incomplete: doctor returned $LASTEXITCODE. Repair the reported checks and rerun." }
if ($SkipMcpHandshake -or $SkipVSCode) {
    Write-Log "INSTALACAO PARCIAL: verificacoes explicitamente ignoradas." "Yellow"
    exit 2
}
Write-Log "INSTALACAO VALIDADA (local checks; agent session must be tested after VS Code restart)." "Green"
Write-Log "Log: $LOG_FILE" "Cyan"
