# Starter Claude Code med VisionClaude-kanalen. Lad vinduet stå åbent.
# Claude Code starter i din brugermappe, så den kan arbejde i alle dine projekter.
$Root = Split-Path -Parent $PSScriptRoot
$env:Path += ";$env:USERPROFILE\.bun\bin;$env:USERPROFILE\.local\bin"

$serverTs = Join-Path $Root 'ClaudeVision\channel\server.ts'
$mcpCfg = Join-Path $env:TEMP 'visionclaude-mcp.json'
@{ mcpServers = @{ visionclaude = @{ command = 'bun'; args = @('run', $serverTs) } } } |
  ConvertTo-Json -Depth 6 | Set-Content -Encoding UTF8 $mcpCfg

$ts = $null
foreach ($exe in @('tailscale', "$env:ProgramFiles\Tailscale\tailscale.exe")) {
  try { $ts = (& $exe ip -4 2>$null | Select-Object -First 1) } catch {}
  if ($ts) { break }
}
Write-Host "`n=== VisionClaude ===" -ForegroundColor Cyan
if ($ts) { Write-Host "Host til iPhone-appen (Tailscale): $ts" -ForegroundColor Green }
else { Write-Warning "Tailscale kører ikke / er ikke logget ind - telefonen kan kun forbinde hjemmefra." }
Write-Host "Port: 18790"
Write-Host "Token: se dashboardet på http://localhost:18790`n"
Write-Host "Arbejdsmappe: $env:USERPROFILE (alle dine projekter)`n" -ForegroundColor Yellow

Set-Location $env:USERPROFILE
claude --mcp-config $mcpCfg --allowedTools "mcp__visionclaude__*" `
  --dangerously-load-development-channels "server:visionclaude"
