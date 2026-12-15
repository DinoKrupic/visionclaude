# VisionClaude - engangsopsætning på Windows
# Kør i PowerShell som administrator:
#   Set-ExecutionPolicy -Scope Process Bypass -Force; .\windows\setup-windows.ps1

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
Write-Host "`n=== VisionClaude Windows-setup ===" -ForegroundColor Cyan
Write-Host "Projektmappe: $Root`n"

function Have($cmd) { [bool](Get-Command $cmd -ErrorAction SilentlyContinue) }
function Refresh-Path {
  $env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' +
              [Environment]::GetEnvironmentVariable('Path','User') + ';' +
              "$env:USERPROFILE\.bun\bin;$env:USERPROFILE\.local\bin"
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
  ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { Write-Warning "Ikke administrator: firewall- og strømindstillinger springes over. Kør igen som administrator for at få dem med." }

# 1. Bun
if (-not (Have bun)) {
  Write-Host "[1/5] Installerer Bun..." -ForegroundColor Yellow
  winget install --id Oven-sh.Bun -e --accept-source-agreements --accept-package-agreements
  Refresh-Path
} else { Write-Host "[1/5] Bun findes: $(bun --version)" -ForegroundColor Green }

# 2. Tailscale
if (-not (Have tailscale) -and -not (Test-Path "$env:ProgramFiles\Tailscale\tailscale.exe")) {
  Write-Host "[2/5] Installerer Tailscale..." -ForegroundColor Yellow
  winget install --id Tailscale.Tailscale -e --accept-source-agreements --accept-package-agreements
  Refresh-Path
} else { Write-Host "[2/5] Tailscale findes" -ForegroundColor Green }

# 3. Claude Code
Refresh-Path
if (-not (Have claude)) {
  Write-Host "[3/5] Installerer Claude Code..." -ForegroundColor Yellow
  Invoke-RestMethod https://claude.ai/install.ps1 | Invoke-Expression
  Refresh-Path
} else { Write-Host "[3/5] Claude Code findes: $(claude --version)" -ForegroundColor Green }

# 4. Afhængigheder til channel-serveren
Write-Host "[4/5] Installerer channel-afhængigheder (bun install)..." -ForegroundColor Yellow
Push-Location (Join-Path $Root 'ClaudeVision\channel')
bun install --no-summary
Pop-Location

# 5. Firewall + strøm (kræver admin)
if ($isAdmin) {
  Write-Host "[5/5] Firewall: tillader port 18790 kun fra Tailscale-net (100.64.0.0/10)" -ForegroundColor Yellow
  Get-NetFirewallRule -DisplayName 'VisionClaude (Tailscale)' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
  New-NetFirewallRule -DisplayName 'VisionClaude (Tailscale)' -Direction Inbound -Protocol TCP `
    -LocalPort 18790 -RemoteAddress 100.64.0.0/10 -Action Allow -Profile Any | Out-Null
  Write-Host "      Strøm: PC'en går ikke i dvale på strøm (skærmen må gerne slukke)" -ForegroundColor Yellow
  powercfg /change standby-timeout-ac 0
  powercfg /change hibernate-timeout-ac 0
} else { Write-Host "[5/5] Sprunget over (ikke admin)" }

Write-Host "`n=== Færdig ===" -ForegroundColor Cyan
Write-Host "Næste trin:"
Write-Host " 1. Åbn Tailscale (ikon ved uret) og log ind. Installer også Tailscale på iPhonen med samme konto."
Write-Host " 2. Hvis du ikke har brugt Claude Code før: kør 'claude' én gang og log ind."
Write-Host " 3. Start VisionClaude: dobbeltklik windows\start-visionclaude.bat"
