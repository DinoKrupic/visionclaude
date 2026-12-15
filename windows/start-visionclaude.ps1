# Starter Claude Code med VisionClaude-kanalen. Lad vinduet stå åbent.
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root
$env:Path += ";$env:USERPROFILE\.bun\bin;$env:USERPROFILE\.local\bin"

$ts = $null
foreach ($exe in @('tailscale', "$env:ProgramFiles\Tailscale\tailscale.exe")) {
  try { $ts = (& $exe ip -4 2>$null | Select-Object -First 1) } catch {}
  if ($ts) { break }
}
Write-Host "`n=== VisionClaude ===" -ForegroundColor Cyan
if ($ts) { Write-Host "Host til iPhone-appen (Tailscale): $ts" -ForegroundColor Green }
else { Write-Warning "Tailscale kører ikke / er ikke logget ind - telefonen kan kun forbinde hjemmefra." }
Write-Host "Port: 18790"
Write-Host "Token: se dashboardet på http://localhost:18790 (åbner automatisk)`n"

claude --dangerously-load-development-channels "server:visionclaude" --allowedTools "mcp__visionclaude__*"
