# Kilo Code Global Setup Installer for Windows 10/11 x64

<img width="1440" height="857" alt="image" src="https://github.com/user-attachments/assets/5fead2fa-77c0-489e-bedd-8a05334be4d9" />

Native installer; dependency downloads and configured MCP services need network access. Credentials are not uploaded by the installer.

## What's included in the executable

- Native **Windows Forms** graphical interface in Portuguese (`KiloCodeSetup.cs`, C# 5.0 / .NET Framework 4.x)
- Real Windows environment detection (`node`, `npm`, `npx`, `git`, `gh`, `python`, `wrangler`, `docker`, `code`, `kilocode.kilo-code` extension)
- Automatic installation via WinGet (only when missing) and VS Code configuration (`settings.json`)
- Idempotent restoration with automatic backup and rollback:
  - `config/kilo.jsonc` (free models, permissions, and 10 MCP servers — Filesystem restricted to `%USERPROFILE%`)
  - `config/model-selection.jsonc` (dynamic selection and 100% free fallback)
  - `config/GLOBAL_EXECUTION_PROTOCOL.md`
  - 20 specialized agent templates (`config/agent/*.md`)
  - 6 global commands (`config/command/*.md`)
- Real diagnostics (`scripts/doctor.ps1`) with MCP JSON-RPC handshake (`initialize` + `tools/list`) and safe termination (`taskkill /T /F`)
- Local credential manager (`scripts/credentials.ps1`) with authenticated **`KENC2:`** encryption (`AES-256-CBC` + `HMAC-SHA256` Encrypt-then-MAC, PBKDF2-SHA256 with 100,000 iterations) — password passed through an environment variable, never through the command line

## Repair after reinstalling Windows

Use the source scripts from the current checkout; older checked-in executables embed
an older configuration. Close VS Code before repair and reopen it afterwards.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1
```

The bootstrap runs on Windows PowerShell 5.1, installs PowerShell 7, pnpm and
Chrome when missing, selects PowerShell 7 in Kilo and VS Code (including its
automation profile), and checks the current user's effective script policy.
It does not change machine or Group Policy. The policy is only changed to
RemoteSigned when the user policy is undefined or explicitly Restricted.
Existing profiles, models, custom MCPs, credentials and user rules are preserved.
Files changed by the repair get local backups; do not upload those backups.
The GUI invokes the same repair/validation scripts. Raw local-to-repository
config sync is intentionally disabled to prevent credential publication;
review and sanitize templates before committing them.

The managed block in `~/.config/kilo/AGENTS.md` is automatically loaded by Kilo.
It requires evidence of tests, actual deployment and results, distinguishes
local from remote environments and prevents false completion reports.
It is not a guarantee of model behavior.

Optional MCPs are not assumed authenticated just because they start:
- Legacy GitHub and Brave entries use existing environment credential references,
  never embedded values. If credentials are missing, the setup disables those
  legacy entries and records why; repair can re-enable setup-disabled entries
  when the required credential becomes available. To intentionally keep one
  disabled, remove its entry from local `setup-mcp-state.json`.
- The archived PostgreSQL and Google Drive templates lack a usable connection/OAuth
  configuration. They are disabled rather than falsely reported as healthy.
  Configure an approved supported server using the existing authorized database
  or Google OAuth connection, then rerun Doctor. The repair does not provision
  a database, create tokens or bypass OAuth/CAPTCHA.
- The actual MCP credential scopes and tool execution must be verified in Kilo.
  Doctor checks the stdio MCP handshake and tool list, not a live authenticated
  transaction. Remote transports, disabled entries and optional failures are
  reported as such. No real account calls are required to run fixture tests.
- Browser automation uses system Chrome and a visible browser by default.
  Doctor launches Chrome in an isolated temporary profile for a smoke test;
  this does not import or reuse personal browser sessions.

### Worktree setup for AUTO WORK or another pnpm repository

Run the installer with an explicit project path (it never modifies other
repositories automatically):

```powershell
pwsh -NoProfile -File .\scripts\configure-worktree.ps1 -Repository "C:\Users\7\Documents\GitHub\auto-work"
```

The helper creates `.kilo/setup-script.cmd` only if the project is a Git root
with a pnpm lockfile and no existing setup script. Review and commit it to
the project so new worktrees inherit it. The script runs
`pnpm.cmd install --frozen-lockfile`, propagates failures, and does not copy
secrets or change the lockfile. Kilo manages base branch selection in Agent
Manager; choose the project's intended branch (usually main). The installer
does not force a branch or delete worktrees.

### Validation and recovery

```powershell
pwsh -NoProfile -File .\tests\setup-tests.ps1
pwsh -NoProfile -File .\scripts\doctor.ps1
```

Required local failures return nonzero. Explicitly skipped checks return 2
and are not a complete installation. Optional/disabled MCPs remain unverified.
After restarting VS Code, create a new Kilo session and request the following
smoke checks: print the actual shell version, run `pnpm --version`, execute
two harmless commands with `&&`, list tools and perform a read-only authorized
call on each enabled MCP, open a harmless page in the visible browser, and
create a test worktree to verify dependency setup. Do not mistake a successful
Doctor for validation inside the agent process.

Fixture tests use temporary directories and mock MCP servers only. A Windows
10/11 clean-host installation, native WinForms compilation and real Kilo
session are required before publishing a new executable.

## How to compile on Windows 10/11 x64

The .NET Framework 4.x `csc.exe` compiler is already built into Windows 10/11 (cost: R$ 0.00).

### Generic Edition (safe for GitHub Releases — no credentials)

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Build-Setup.ps1
```

Generated output:
- `dist\KiloCode-Setup.exe`
- `dist\KiloCode-Setup.exe.sha256`

### Portable Personal Edition (with embedded encrypted backup — DO NOT PUBLISH)

```powershell
# 1. Create the authenticated KENC2 backup (the password will be requested securely)
.\scripts\credentials.ps1 backup -Output .\backup.enc

# 2. Generate the personal executable with the embedded backup.enc
.\Build-Setup.ps1 -PersonalBackupEnc .\backup.enc

# 3. Remove backup.enc from the disk after confirming the executable
```

## How to publish the generic release on GitHub

After validating `dist\KiloCode-Setup.exe` on a clean Windows host (Windows Sandbox or VM):

```powershell
git add KiloCodeSetup.cs Build-Setup.ps1 compile.ps1 scripts config/config config/scripts README.md
git commit -m "feat: finalize native WinForms Kilo Code Setup 2.0"
git push origin main
git tag v2.0.0
git push origin v2.0.0
gh release create v2.0.0 dist\KiloCode-Setup.exe dist\KiloCode-Setup.exe.sha256 --title "Kilo Code Setup 2.0" --notes "Native generic Windows 10/11 x64 installer (without credentials)."
```

## Security

- **NEVER** publish `KiloCode-Setup-Personal.exe`, `.enc` files, or `.env.local` files on GitHub.
- The `Build-Setup.ps1` script automatically removes `.env.local`, `*.enc`, and `CREDENTIALS_AUDIT.md` before packaging `config.zip`.
- Recommendation: rotate any old tokens that were previously stored in `docs/CREDENTIALS_AUDIT.md`.

## License

## Powered by Kilo Code

This project is built around [Kilo Code](https://github.com/Kilo-Org/kilocode), an open-source AI-powered coding assistant for Visual Studio Code.

Kilo Code Setup extends the developer experience by providing a native Windows installer, automated environment configuration, specialized AI agents, MCP integrations, diagnostics and portable backups.

### Official Kilo Code Resources

- [Official Website](https://kilocode.ai/)
- [GitHub Repository](https://github.com/Kilo-Org/kilocode)
- [Documentation](https://kilocode.ai/docs)

### Acknowledgments

Special thanks to @Kilo-Org and the entire Kilo Code open-source community for building and maintaining an AI-powered development ecosystem.

This is an independent, community-driven project. It is not officially affiliated with, endorsed by or maintained by the Kilo Code team.

MIT
