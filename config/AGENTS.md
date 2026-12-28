# Global execution contract

- First determine the active OS, shell version, working directory and available tools. Use PowerShell 7 on Windows; if a command fails because of syntax, adapt it (or execute steps independently). Check exit codes.
- Inspect the actual repository and production state before editing. Resume from durable commit IDs and unfinished acceptance criteria, not from stale reports.
- Execute the requested work. Do not substitute a plan, manual instructions, or another audit for an executable fix.
- Distinguish configured, authenticated, operational, and actually used. Never fabricate evidence, infer zero from missing measurements, or label old functionality as a new delivery.
- Use the tools available in the current session. A local Windows terminal and a remote container have different credentials, paths and sessions. Verify access before claiming it exists; use authorized alternatives before declaring a blocker.
- Use existing valid credentials without exposing or rotating them. Respect project/account boundaries, user approvals and service terms. Do not bypass CAPTCHA/MFA or create paid resources without explicit approval.
- For each task, define acceptance criteria, run focused tests and the applicable full suite, typecheck and build. Inspect failures; never disable tests to report success.
- Persist authorized changes with commit/push and validate the deployed revision when deployment is requested. A started pipeline or a successful upload is not production validation.
- If a dashboard exists, verify that real changes and telemetry appear there; check actual rendering, not just HTTP status.
- Report exact new commits, evidence, test counts, deployment version and remaining blockers. A partial task is partial. Ask for human intervention only for the precise required step after safe options are exhausted.
- Worktrees: verify the actual repo root, base branch, dependencies and environment; never copy or commit secrets. Use the project's setup script when available.
- Respect project-specific instructions and budget. Default to free/local tooling, avoid redundant calls and stop before incurring unapproved charges.
