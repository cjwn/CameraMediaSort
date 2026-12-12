$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'MediaDate.ps1')
$script:passed = 0
function Assert-True($Condition,[string]$Message) {
  if (-not $Condition) { throw $Message }
  $script:passed++
}
function New-MetadataItem([hashtable]$Values) {
  $item = [pscustomobject]@{ Values=$Values; Queried=(New-Object 'System.Collections.Generic.List[string]') }
  $item | Add-Member ScriptMethod ExtendedProperty {
    param($name)
    $this.Queried.Add($name)
    return $this.Values[$name]
  }
  return $item
}
foreach ($value in @('00:00:58','23:59:59','58','2026','2026-11','not a date','',0,[timespan]::FromSeconds(58))) {
  Assert-True ($null -eq (Convert-CaptureDate $value)) "Rejected non-date: $value"
}
Assert-True ((Convert-CaptureDate '2025:05:26 10:12:16').ToString('yyyy-MM-dd') -eq '2025-05-26') 'EXIF full date'
Assert-True ((Convert-CaptureDate '2025-05-26T10:12:16Z').Kind -eq 'Utc') 'ISO timestamp kind'
Assert-True ($null -eq (Convert-CaptureDate '2025-02-30')) 'Invalid calendar date rejected'
$china = [TimeZoneInfo]::FindSystemTimeZoneById('China Standard Time')
$item = New-MetadataItem @{
  'System.Photo.DateTaken'=[datetime]'2025-05-26T10:12:16'
  'System.Media.DateEncoded'=[datetime]'2020-01-01T00:00:00'
  'System.Media.Duration'='00:00:58'
}
$photo = Resolve-MediaDate $item '.jpg' ([datetime]'2026-11-01') -VideoTimeZone $china
Assert-True ($photo.Date.ToString('yyyy-MM-dd') -eq '2025-05-26') 'Photo EXIF beats file timestamps'
Assert-True ($photo.Source -eq 'System.Photo.DateTaken') 'Photo source recorded'
Assert-True ($item.Queried.Count -eq 1 -and $item.Queried[0] -eq 'System.Photo.DateTaken') 'No positional columns or unrelated properties'
$item = New-MetadataItem @{'System.Media.DateEncoded'=[datetime]'2017-01-20T17:23:23';'System.Media.Duration'='00:00:58'}
$video = Resolve-MediaDate $item '.MP4' ([datetime]'2026-11-01') -VideoTimeZone $china
Assert-True ($video.Date.ToString('yyyy-MM-dd HH:mm:ss') -eq '2017-01-21 01:23:23') 'UTC video date converted to local calendar day'
Assert-True ($video.Source -eq 'System.Media.DateEncoded') 'Video source recorded'
$item = New-MetadataItem @{'System.Media.Duration'='00:00:58'}
$unknown = Resolve-MediaDate $item '.mov' ([datetime]'2026-11-01')
Assert-True ($null -eq $unknown.Date -and $unknown.Source -eq 'Unknown') 'Duration does not become run date'
$fallback = Resolve-MediaDate $item '.mov' ([datetime]'2024-01-02') -MissingDatePolicy LastWriteTime
Assert-True ($fallback.Date.Year -eq 2024 -and $fallback.Source -eq 'File.LastWriteTime') 'Explicit modification-time fallback recorded'
$bad = New-MetadataItem @{'System.Photo.DateTaken'='00:00:58'}
Assert-True ($null -eq (Resolve-MediaDate $bad '.rw2' ([datetime]'2026-11-01')).Date) 'Time-only property rejected'
$raw = Resolve-MediaDate (New-MetadataItem @{}) '.rw2' ([datetime]'2026-11-01')
Assert-True ($null -eq $raw.Date) 'Missing RAW metadata not borrowed from JPG'

$root = Join-Path ([IO.Path]::GetTempPath()) ('CameraMediaSort-date-test-' + [guid]::NewGuid().ToString('N'))
$source = Join-Path $root 'input'
[void][IO.Directory]::CreateDirectory($source)
foreach ($n in 1..3) {
  $path = Join-Path $source ('CAM_{0:D4}.jpg' -f $n)
  [IO.File]::WriteAllBytes($path,[byte[]](1,2,3))
  $year = 2024
  if ($n -eq 2) { $year = 2025 }
  [IO.File]::SetLastWriteTime($path,[datetime]::new($year,5,1))
}
$engine = Join-Path (Split-Path $PSScriptRoot -Parent) 'Sort-MediaByDate.ps1'
$status = Join-Path $root 'state.json'
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $engine -Source $source -Destination (Join-Path $root 'output') -Preview -MissingDatePolicy LastWriteTime -StatusFile $status *> (Join-Path $root 'details.log')
Assert-True ($LASTEXITCODE -eq 0) 'Unordered date preview succeeds'
$state = [IO.File]::ReadAllText($status) | ConvertFrom-Json
Assert-True ($state.Inferred -eq 0 -and $state.DateReads -eq 3) 'Missing embedded metadata forces individual reads'
Assert-True ($state.Folders.Count -eq 2) 'Same-day endpoints do not hide different middle day'
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $engine -Source $source -Destination (Join-Path $root 'fast-fallback') -Preview -MissingDatePolicy LastWriteTime -FastDateInference -StatusFile $status *> (Join-Path $root 'fast.log')
Assert-True ($LASTEXITCODE -eq 0) 'Fast mode with missing metadata succeeds'
$state = [IO.File]::ReadAllText($status) | ConvertFrom-Json
Assert-True ($state.Inferred -eq 0 -and $state.Folders.Count -eq 2) 'Fallback timestamps cannot seed inference'
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $engine -Source $source -Destination (Join-Path $root 'unknown') -Preview -StatusFile $status *> (Join-Path $root 'unknown.log')
Assert-True ($LASTEXITCODE -eq 0) 'Missing metadata preview succeeds'
$state = [IO.File]::ReadAllText($status) | ConvertFrom-Json
Assert-True ($state.Folders.Count -eq 1 -and $state.Folders[0].Folder.EndsWith('Unknown-Date')) 'Default missing date folder'
Write-Output "PASS: $passed date regression checks; fixtures: $root"
