@echo off
setlocal
cd /d "%~dp0.."
where pnpm.cmd >nul 2>&1
if errorlevel 1 exit /b 1
if not exist pnpm-lock.yaml exit /b 1
call pnpm.cmd install --frozen-lockfile
exit /b %errorlevel%
