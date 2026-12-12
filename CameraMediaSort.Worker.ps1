param(
  [string]$Source,
  [string]$Destination,
  [ValidateSet('Move','Copy')][string]$Mode = 'Move',
  [string]$StatusFile,
  [string]$CancelFile,
  [Parameter(Mandatory = $true)][string]$LogFile,
  [switch]$Recurse,
  [switch]$Preview,
  [switch]$UseRobocopy,
  [string]$ResumeAudit,
  [ValidateSet('Unknown','LastWriteTime')][string]$MissingDatePolicy = 'Unknown',
  [switch]$FastDateInference = $true
)

$ErrorActionPreference = 'Stop'
$engineArguments = @{
  Source = $Source; Destination = $Destination; Mode = $Mode
  StatusFile = $StatusFile; CancelFile = $CancelFile
  Recurse = $Recurse; Preview = $Preview; UseRobocopy = $UseRobocopy
  AuditFile = $(if ($ResumeAudit) { $ResumeAudit } else { Join-Path (Split-Path -Parent $LogFile) 'events.jsonl' })
  MissingDatePolicy = $MissingDatePolicy; FastDateInference = $FastDateInference; ResumeAudit = $ResumeAudit
}
try {
  @{ StartedAt=[datetime]::Now.ToString('o'); Source=$Source; Destination=$Destination; Mode=$Mode; Preview=[bool]$Preview; Recurse=[bool]$Recurse; Robocopy=[bool]$UseRobocopy; MissingDatePolicy=$MissingDatePolicy; FastDateInference=[bool]$FastDateInference } |
    ConvertTo-Json | Set-Content -LiteralPath (Join-Path (Split-Path -Parent $LogFile) 'run.json') -Encoding UTF8
  ('Source: {0}{1}Destination: {2}{1}Mode: {3}; Preview: {4}' -f $Source,[Environment]::NewLine,$Destination,$Mode,[bool]$Preview) |
    Out-File -LiteralPath $LogFile -Encoding utf8
  & (Join-Path $PSScriptRoot 'Sort-MediaByDate.ps1') @engineArguments *>&1 |
    Out-File -LiteralPath $LogFile -Encoding utf8 -Width 4096 -Append
  if ($LASTEXITCODE -eq 2) { exit 2 }
} catch {
  $_ | Out-String -Width 4096 | Out-File -LiteralPath $LogFile -Encoding utf8 -Append
  exit 1
}
