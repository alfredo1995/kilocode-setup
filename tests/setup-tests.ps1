# Run on PowerShell 7; uses temporary fixtures and dummy credentials only.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'scripts/setup-common.ps1')
$testDir = Join-Path ([IO.Path]::GetTempPath()) ("kilo-test-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testDir | Out-Null
function Assert($Condition, [string]$Message) { if (-not $Condition) { throw $Message }; Write-Host "[PASS] $Message" }
try {
    $fixture = Join-Path $testDir 'kilo.jsonc'
    $template = Join-Path $root 'config/kilo.jsonc'
    $env:GITHUB_TOKEN = 'dummy-for-test'
    $env:BRAVE_API_KEY = 'dummy-for-test'
    [IO.File]::WriteAllText($fixture,'{"mcp":{"custom":{"type":"remote","url":"https://example.com/a,}","enabled":false}},"model":"existing-model","extra":{"setting":true},}')
    Set-KiloConfiguration $fixture $template $testDir 'pwsh'
    $cfg = Read-KiloJson $fixture
    Assert ($cfg.model -eq 'existing-model') 'Existing model preserved'
    Assert ($cfg.mcp.custom.url -eq 'https://example.com/a,}' -and -not $cfg.mcp.custom.enabled) 'Custom MCP and JSONC quoted punctuation preserved'
    Assert ($cfg.shell -eq 'pwsh') 'Kilo shell explicitly selected'
    Assert ($cfg.mcp.filesystem.command[-1] -eq $testDir) 'Filesystem root restricted to selected directory'
    Assert ($cfg.mcp.github.environment.GITHUB_PERSONAL_ACCESS_TOKEN -in @('{env:GITHUB_TOKEN}','{env:GITHUB_PERSONAL_ACCESS_TOKEN}')) 'GitHub uses env reference not token literal'
    Assert (-not ([IO.File]::ReadAllText($fixture).Contains('dummy-for-test'))) 'Credentials not written into configuration'
    Assert (-not $cfg.mcp.postgres.enabled -and -not $cfg.mcp.'google-drive'.enabled) 'Incomplete legacy servers not reported as working'
    $bytes = [IO.File]::ReadAllText($fixture)
    Set-KiloConfiguration $fixture $template $null 'pwsh'
    Assert ([IO.File]::ReadAllText($fixture) -ceq $bytes) 'Repair is idempotent and preserves custom filesystem scope'
    $recoveryDir = Join-Path $testDir 'recovery'
    New-Item -ItemType Directory -Path $recoveryDir | Out-Null
    $recovery = Join-Path $recoveryDir 'kilo.jsonc'
    Remove-Item Env:GITHUB_TOKEN,Env:GITHUB_PERSONAL_ACCESS_TOKEN,Env:BRAVE_API_KEY -ErrorAction SilentlyContinue
    # Test missing credential branch only if no real user/machine credentials exist.
    if (-not (Get-KiloCredential 'GITHUB_TOKEN') -and -not (Get-KiloCredential 'GITHUB_PERSONAL_ACCESS_TOKEN')) {
        Set-KiloConfiguration $recovery $template $testDir 'pwsh'
        Assert (-not (Read-KiloJson $recovery).mcp.github.enabled) 'Missing GitHub credential leaves legacy MCP disabled'
        $env:GITHUB_TOKEN = 'dummy-recovery'
        Set-KiloConfiguration $recovery $template $null 'pwsh'
        Assert ((Read-KiloJson $recovery).mcp.github.enabled) 'Repair re-enables only setup-disabled GitHub when credential appears'
    }
    $rules = Join-Path $testDir 'AGENTS.md'
    [IO.File]::WriteAllText($rules,'# Personal rules')
    Set-KiloManagedRules $rules 'new rules'
    $first = [IO.File]::ReadAllText($rules)
    Set-KiloManagedRules $rules 'new rules'
    Assert ([IO.File]::ReadAllText($rules) -ceq $first) 'Managed rule insertion is idempotent'
    Set-KiloManagedRules $rules 'updated rules'
    $new = [IO.File]::ReadAllText($rules)
    Assert ($new.Contains('# Personal rules') -and $new.Contains('updated rules') -and -not $new.Contains('new rules')) 'Rule update preserves personal rules'
    $bad = Join-Path $testDir 'invalid.json'
    [IO.File]::WriteAllText($bad,'{invalid')
    $threw = $false
    try { Set-KiloConfiguration $bad $template $testDir 'pwsh' } catch { $threw = $true }
    Assert ($threw -and [IO.File]::ReadAllText($bad) -eq '{invalid') 'Malformed configuration fails closed without overwriting'
    $project = Join-Path $testDir 'worktree-fixture'
    New-Item -ItemType Directory -Path $project | Out-Null
    & git -C $project init --quiet
    if ($LASTEXITCODE -ne 0) { throw 'fixture git init failed' }
    [IO.File]::WriteAllText((Join-Path $project 'pnpm-lock.yaml'),'lockfileVersion: 9')
    & (Join-Path $root 'scripts/configure-worktree.ps1') -Repository $project
    $hook=Join-Path $project '.kilo/setup-script.cmd'
    Assert (Test-Path -LiteralPath $hook) 'Worktree hook created for pnpm git repo'
    [IO.File]::WriteAllText($hook,'existing custom hook')
    & (Join-Path $root 'scripts/configure-worktree.ps1') -Repository $project
    Assert ([IO.File]::ReadAllText($hook) -eq 'existing custom hook') 'Existing worktree setup preserved'
    # Load just the handshake function from the AST, rather than running Windows-only doctor.
    $t=$null; $e=$null
    $ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'scripts/doctor.ps1'),[ref]$t,[ref]$e)
    $fn=$ast.Find({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Test-McpStdioHandshake'},$true)
    . ([scriptblock]::Create($fn.Extent.Text))
    $node = (Get-Command node).Source
    $server = Join-Path $testDir 'mock.js'
    [IO.File]::WriteAllText($server,@'
const rl = require("readline").createInterface({input:process.stdin});
rl.on("line", line => {
  const r=JSON.parse(line);
  if(r.id===1) setTimeout(()=>console.log(JSON.stringify({jsonrpc:"2.0",id:1,result:{protocolVersion:"2024-11-05"}})),700);
  if(r.id===2 && process.argv[2]!=="no-list") console.log(JSON.stringify({jsonrpc:"2.0",id:2,result:{tools:[{name:"mock"}]}}));
});
'@)
    # mock exits when stdin closes; production Windows doctor also kills only spawned tree.
    $res=Test-McpStdioHandshake -CommandParts @($node,$server,'ok') -TimeoutSeconds 4
    Assert ($res.Ok -and $res.Tools -eq 1) 'Delayed initialize and tools/list handshake succeeds'
    $res=Test-McpStdioHandshake -CommandParts @($node,$server,'no-list') -TimeoutSeconds 2
    Assert (-not $res.Ok) 'Initialize without tools/list is not a successful handshake'
} finally {
    Remove-Item -LiteralPath $testDir -Recurse -Force
}
