param(
  [Parameter(Mandatory = $true)]
  [string]$Source,

  [string]$Destination,

  [ValidateSet("Copy", "Move")]
  [string]$Mode = "Move",

  [string]$DateFormat = "yyyy-MM-dd",

  [switch]$Recurse,

  [switch]$Preview,

  [switch]$UseRobocopy,

  [string]$StatusFile,

  [string]$CancelFile,

  [string]$AuditFile,
  [string]$ResumeAudit,

  [ValidateSet('Unknown','LastWriteTime')]
  [string]$MissingDatePolicy = 'Unknown',

  [switch]$FastDateInference = $true
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot 'MediaDate.ps1')
$statusClock = [Diagnostics.Stopwatch]::StartNew()
$lastStatusTime = -1000L
$lastStatusStage = ''
$completedFiles = 0
$completedBytes = 0L
$analysisDone = 0
$totalFiles = 0
$completedFolders = @{}
$skippedFiles = 0
$skippedExtensions = @{}
$requestedMode = $Mode

function Write-Audit {
  param([string]$Event, [hashtable]$Data = @{})
  if (-not $AuditFile) { return }
  $record = @{ Time = [datetime]::Now.ToString('o'); Event = $Event }
  foreach ($key in $Data.Keys) { $record[$key] = $Data[$key] }
  [IO.File]::AppendAllText($AuditFile, (($record | ConvertTo-Json -Compress -Depth 6) + [Environment]::NewLine), (New-Object Text.UTF8Encoding($false)))
}

trap {
  if ($_.Exception -is [OperationCanceledException]) {
    Write-Audit 'RunStopped' @{ Completed=$completedFiles; Total=$totalFiles; StagingRoot=$stagingRoot }
    Write-RunStatus 'Stopped' $completedFiles $totalFiles -Force
    Write-Host "Stopped. Completed: $completedFiles; remaining: $($totalFiles - $completedFiles)."
    if ($stagingRoot) { Write-Host "Staging files preserved at: $stagingRoot" }
    exit 2
  }
  Write-Audit 'RunFailed' @{ Completed=$completedFiles; Total=$totalFiles; Error=$_.Exception.ToString(); StagingRoot=$stagingRoot }
  Write-RunStatus 'Failed' $completedFiles $totalFiles $_.Exception.Message -Force
  throw $_
}

function Test-CancelRequested {
  if ($CancelFile -and [IO.File]::Exists($CancelFile)) {
    throw [OperationCanceledException]::new('Stop requested by user.')
  }
}

function Write-RunStatus {
  param([string]$Stage, [int]$Done = 0, [int]$Total = 0, [string]$CurrentFile = '', [switch]$Force)
  if (-not $StatusFile) { return }
  if (-not $Force -and $Stage -eq $script:lastStatusStage -and
      ($statusClock.ElapsedMilliseconds - $script:lastStatusTime) -lt 200) { return }
  $rows = @($summary | Where-Object { $null -ne $_ } | ForEach-Object { @{ Folder = $_.Name; Count = $_.Count; Completed = [int]$completedFolders[$_.Name] } })
  $state = @{
    Stage = $Stage; Done = $Done; Total = $Total; CurrentFile = $CurrentFile
    Folders = $rows; DateReads = $directDateReads; Inferred = $inferredDateReads
    Source = $Source; Destination = $Destination; Mode = $requestedMode; Preview = [bool]$Preview
    AuditFile = $AuditFile; SkippedFiles = $skippedFiles
    CompletedBytes = $completedBytes; TotalBytes = $totalBytes
    StagingRoot = $stagingRoot; RobocopyLog = $robocopyLog
    UpdatedAt = [datetime]::UtcNow.ToString('o')
  }
  if ($transferWatch -and $transferWatch.Elapsed.TotalSeconds -gt 0) {
    $state.MBps = [math]::Round($completedBytes / 1MB / $transferWatch.Elapsed.TotalSeconds, 1)
  }
  $snapshot = $state | ConvertTo-Json -Depth 5
  $pendingStatus = "$StatusFile.pending"
  try {
    [IO.File]::WriteAllText($pendingStatus, $snapshot)
    if ([IO.File]::Exists($StatusFile)) {
      [IO.File]::Replace($pendingStatus, $StatusFile, [NullString]::Value)
    } else {
      [IO.File]::Move($pendingStatus, $StatusFile)
    }
  } catch [IO.IOException] {
    if ($Force) { Write-Warning "Could not publish final progress: $($_.Exception.Message)" }
  }
  $script:lastStatusTime = $statusClock.ElapsedMilliseconds
  $script:lastStatusStage = $Stage
}

if (-not $AuditFile) {
  $logRoot = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'CameraMediaSort\Logs'
  $runLogFolder = Join-Path $logRoot ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N'))
  [void][IO.Directory]::CreateDirectory($runLogFolder)
  $AuditFile = Join-Path $runLogFolder 'events.jsonl'
}
Write-Audit 'RunStarted' @{ Source=$Source; Destination=$Destination; Mode=$Mode; Preview=[bool]$Preview; Recurse=[bool]$Recurse; Robocopy=[bool]$UseRobocopy; MissingDatePolicy=$MissingDatePolicy; FastDateInference=[bool]$FastDateInference; VideoTimeZone=[TimeZoneInfo]::Local.Id }
Write-Host "Audit log: $AuditFile"
Write-RunStatus 'Scanning'
Test-CancelRequested

$mediaExtensions = @(
  ".jpg", ".jpeg", ".png", ".heic", ".heif", ".gif", ".tif", ".tiff", ".hif",
  ".rw2", ".raw", ".dng", ".cr2", ".cr3", ".nef", ".nrw", ".arw", ".srf", ".sr2",
  ".orf", ".ori", ".raf", ".pef", ".srw", ".x3f", ".erf", ".kdc", ".dcr", ".mrw",
  ".mp4", ".mov", ".avi", ".mkv", ".mts", ".m2ts", ".mpg", ".mpeg", ".wmv",
  ".xml"
)

$mediaPatterns = $mediaExtensions | ForEach-Object { "*$_" }

function Get-SafeName {
  param(
    [string]$Folder,
    [string]$FileName
  )

  $target = Join-Path $Folder $FileName
  if (-not (Test-Path -LiteralPath $target)) {
    return $target
  }

  $name = [IO.Path]::GetFileNameWithoutExtension($FileName)
  $ext = [IO.Path]::GetExtension($FileName)
  $i = 1

  do {
    $target = Join-Path $Folder ("{0} ({1}){2}" -f $name, $i, $ext)
    $i++
  } while (Test-Path -LiteralPath $target)

  return $target
}

function Invoke-FileTransfer {
  param(
    $File,
    [string]$Target,
    [string]$TransferMode
  )

  if ($TransferMode -eq "Move") {
    try {
      [IO.File]::Move($File.FullName, $Target)
      return
    } catch {
      Move-Item -LiteralPath $File.FullName -Destination $Target
      return
    }
  }

  try {
    [IO.File]::Copy($File.FullName, $Target, $false)
  } catch {
    Copy-Item -LiteralPath $File.FullName -Destination $Target
  }
}

function Test-IsSameOrChildPath {
  param(
    [string]$Parent,
    [string]$Child
  )

  $parentFull = [IO.Path]::GetFullPath($Parent).TrimEnd('\')
  $childFull = [IO.Path]::GetFullPath($Child).TrimEnd('\')

  return $childFull.Equals($parentFull, [StringComparison]::OrdinalIgnoreCase) -or
    $childFull.StartsWith($parentFull + "\", [StringComparison]::OrdinalIgnoreCase)
}

function Invoke-RobocopyStage {
  param(
    [string]$From,
    [string]$To,
    [string]$TransferMode,
    [switch]$IncludeSubfolders
  )

  $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
  $stage = Join-Path $To ("_media_sort_incoming_{0}_{1}" -f $stamp, [guid]::NewGuid().ToString('N'))

  if (Test-IsSameOrChildPath -Parent $From -Child $stage) {
    throw "When using -UseRobocopy, destination must not be inside the source folder."
  }

  New-Item -ItemType Directory -Force -Path $stage | Out-Null
  $script:stagingRoot = $stage
  $script:robocopyLog = Join-Path (Split-Path -Parent $AuditFile) ('robocopy-' + [guid]::NewGuid().ToString('N') + '.log')

  $args = @($From, $stage)
  $args += $mediaPatterns

  if ($IncludeSubfolders) {
    $args += "/E"
  }

  if ($TransferMode -eq "Move") {
    $args += "/MOV"
  }

  $args += @("/COPY:DAT", "/DCOPY:DAT", "/R:2", "/W:1", "/ETA", "/UNILOG:$robocopyLog")

  Write-Host ""
  Write-Host "Robocopy staging:"
  Write-Host "  From: $From"
  Write-Host "  To:   $stage"
  Write-Host ""

  $nativeInfo = New-Object Diagnostics.ProcessStartInfo
  $nativeInfo.FileName = (Get-Command robocopy.exe -ErrorAction Stop).Source
  $nativeInfo.Arguments = ($args | ForEach-Object { '"' + ($_ -replace '(\\+)$', '$1$1') + '"' }) -join ' '
  $nativeInfo.UseShellExecute = $false
  $nativeInfo.CreateNoWindow = $true
  $nativeProcess = [Diagnostics.Process]::Start($nativeInfo)
  try {
    while (-not $nativeProcess.WaitForExit(200)) {
      Write-RunStatus 'Robocopy staging' -CurrentFile $stage
      if ($CancelFile -and [IO.File]::Exists($CancelFile)) {
        $nativeProcess.Kill()
        $nativeProcess.WaitForExit()
        Test-CancelRequested
      }
    }
    $exitCode = $nativeProcess.ExitCode
  } finally { $nativeProcess.Dispose() }
  if (Test-Path -LiteralPath $robocopyLog) {
    Get-Content -LiteralPath $robocopyLog -Encoding Unicode | ForEach-Object { Write-Host $_ }
  }
  Test-CancelRequested

  if ($exitCode -ge 8) {
    throw "Robocopy failed with exit code $exitCode. Staging folder was left at: $stage"
  }

  return $stage
}

if (-not (Test-Path -LiteralPath $Source -PathType Container)) {
  throw "Source folder does not exist: $Source"
}

if ([string]::IsNullOrWhiteSpace($Destination)) {
  $Destination = $Source
}

if ($DateFormat -cmatch "[HhmsfFtT]") {
  throw "DateFormat must only include date parts. For example: yyyy-MM-dd or yyyy\\MM\\dd"
}

if (-not (Test-Path -LiteralPath $Destination -PathType Container)) {
  New-Item -ItemType Directory -Force -Path $Destination | Out-Null
}

$sourceItem = Get-Item -LiteralPath $Source
$destinationItem = Get-Item -LiteralPath $Destination
$stagingRoot = $null

if ($UseRobocopy -and -not $Preview) {
  Get-ChildItem -LiteralPath $sourceItem.FullName -File -Recurse:$Recurse | ForEach-Object {
    Test-CancelRequested
    if ($mediaExtensions -notcontains $_.Extension.ToLowerInvariant()) {
      $skippedFiles++
      $extension = $_.Extension.ToLowerInvariant()
      if (-not $extension) { $extension = '(none)' }
      $skippedExtensions[$extension] = [int]$skippedExtensions[$extension] + 1
    }
    Write-RunStatus 'Scanning' -CurrentFile $_.Name
  }
  Write-RunStatus 'Robocopy staging'
  $stagedSource = Invoke-RobocopyStage `
    -From $sourceItem.FullName `
    -To $destinationItem.FullName `
    -TransferMode $Mode `
    -IncludeSubfolders:$Recurse

  $Source = $stagedSource
  $stagingRoot = $stagedSource
  $sourceItem = Get-Item -LiteralPath $Source
  $Mode = "Move"
}

$shell = New-Object -ComObject Shell.Application
$folderCache = @{}
$dateCache = @{}
$dateInfoCache = @{}
$directDateReads = 0
$inferredDateReads = 0

function Get-MediaDate {
  param($File)

  Test-CancelRequested
  Write-RunStatus 'Analyzing dates' $analysisDone $totalFiles $File.Name

  if ($dateCache.ContainsKey($File.FullName)) {
    return $dateCache[$File.FullName]
  }

  if (-not $folderCache.ContainsKey($File.DirectoryName)) {
    $folderCache[$File.DirectoryName] = $shell.Namespace($File.DirectoryName)
  }

  $folder = $folderCache[$File.DirectoryName]
  $item = $null
  if ($null -ne $folder) { $item = $folder.ParseName($File.Name) }
  $dateInfo = Resolve-MediaDate -Item $item -Extension $File.Extension -LastWriteTime $File.LastWriteTime -MissingDatePolicy $MissingDatePolicy
  $takenDate = $dateInfo.Date

  $script:directDateReads++
  $dateCache[$File.FullName] = $takenDate
  $dateInfoCache[$File.FullName] = $dateInfo
  $dateText = $null
  if ($null -ne $takenDate) { $dateText = $takenDate.ToString('yyyy-MM-dd HH:mm:ss') }
  Write-Audit 'DateRead' @{ Source=$File.FullName; DateSource=$dateInfo.Source; Date=$dateText; Property=$dateInfo.Property; Raw=$dateInfo.Raw; ReadError=$dateInfo.ReadError; VideoTimeZone=$dateInfo.VideoTimeZone }
  return $takenDate
}

function New-Action {
  param(
    $File,
    [Nullable[datetime]]$Date,
    [switch]$Inferred,
    [string]$InferenceBasis,
    [string]$CompanionPath
  )

  Test-CancelRequested
  $script:analysisDone++
  Write-RunStatus 'Analyzing dates' $analysisDone $totalFiles $File.Name

  if ($Inferred -and $dateInfoCache.ContainsKey($File.FullName)) { $Inferred = $false; $Date = $dateInfoCache[$File.FullName].Date }
  if ($Inferred) {
    $script:inferredDateReads++
  }

  $dateFolder = 'Unknown-Date'
  if ($null -ne $Date) { $dateFolder = $Date.ToString($DateFormat) }
  $targetFolder = Join-Path $destinationItem.FullName $dateFolder
  $dateSource = 'Inferred'
  if ($CompanionPath) { $dateSource = 'CompanionPhoto' }
  elseif (-not $Inferred) { $dateSource = $dateInfoCache[$File.FullName].Source }
  $dateText = $null
  if ($null -ne $Date) { $dateText = $Date.ToString('yyyy-MM-dd HH:mm:ss') }
  Write-Audit 'Classification' @{ Source=$File.FullName; Date=$dateText; DateSource=$dateSource; TargetFolder=$targetFolder; InferenceBasis=$InferenceBasis; CompanionPath=$CompanionPath }

  [pscustomobject]@{
    File = $File
    Date = $Date
    TargetFolder = $targetFolder
    Inferred = [bool]$Inferred
    DateSource = $dateSource
  }
}

function Get-NumberedInfo {
  param($File)

  if ($File.BaseName -notmatch "^(.*?)(\d+)$") {
    return $null
  }

  $numberText = $matches[2]

  [pscustomobject]@{
    File = $File
    Prefix = $matches[1]
    NumberText = $numberText
    Number = [int64]$numberText
    Width = $numberText.Length
    GroupKey = "{0}|{1}|{2}|{3}" -f $File.DirectoryName.ToLowerInvariant(), $matches[1].ToLowerInvariant(), $numberText.Length, $File.Extension.ToLowerInvariant()
  }
}

function Add-InferredRangeActions {
  param(
    $Buckets,
    [int]$Start,
    [int]$End,
    [System.Collections.ArrayList]$Output
  )

  if ($Start -gt $End) {
    return
  }

  $firstDate = Get-MediaDate $Buckets[$Start].Files[0]
  $lastDate = Get-MediaDate $Buckets[$End].Files[0]
  if ($null -eq $firstDate -or $null -eq $lastDate -or
      $dateInfoCache[$Buckets[$Start].Files[0].FullName].Source -eq 'File.LastWriteTime' -or
      $dateInfoCache[$Buckets[$End].Files[0].FullName].Source -eq 'File.LastWriteTime' -or $firstDate -gt $lastDate) {
    for ($i=$Start; $i -le $End; $i++) {
      foreach ($file in $Buckets[$i].Files) { [void]$Output.Add((New-Action -File $file -Date (Get-MediaDate $file))) }
    }
    return
  }
  $startDate = $firstDate.Date
  $endDate = $lastDate.Date
  $basis = '{0} to {1}' -f $Buckets[$Start].Files[0].FullName, $Buckets[$End].Files[0].FullName

  if ($startDate -eq $endDate) {
    for ($i = $Start; $i -le $End; $i++) {
      foreach ($file in $Buckets[$i].Files) {
        [void]$Output.Add((New-Action -File $file -Date $startDate -Inferred -InferenceBasis $basis))
      }
    }
    return
  }

  if ($Start -eq $End) {
    foreach ($file in $Buckets[$Start].Files) {
      [void]$Output.Add((New-Action -File $file -Date (Get-MediaDate $file)))
    }
    return
  }

  $low = $Start + 1
  $high = $End

  while ($low -lt $high) {
    $mid = [int][math]::Floor(($low + $high) / 2)
    $midValue = Get-MediaDate $Buckets[$mid].Files[0]
    if ($null -eq $midValue -or $dateInfoCache[$Buckets[$mid].Files[0].FullName].Source -eq 'File.LastWriteTime') {
      for ($i=$Start; $i -le $End; $i++) {
        foreach ($file in $Buckets[$i].Files) { [void]$Output.Add((New-Action -File $file -Date (Get-MediaDate $file))) }
      }
      return
    }
    $midDate = $midValue.Date

    if ($midDate -eq $startDate) {
      $low = $mid + 1
    } else {
      $high = $mid
    }
  }

  $changeAt = $low

  for ($i = $Start; $i -lt $changeAt; $i++) {
    foreach ($file in $Buckets[$i].Files) {
      [void]$Output.Add((New-Action -File $file -Date $startDate -Inferred -InferenceBasis $basis))
    }
  }

  Add-InferredRangeActions -Buckets $Buckets -Start $changeAt -End $End -Output $Output
}

$scanFiles = New-Object 'System.Collections.Generic.List[System.IO.FileInfo]'
Get-ChildItem -LiteralPath $sourceItem.FullName -File -Recurse:$Recurse |
  ForEach-Object {
    Test-CancelRequested
    if ($mediaExtensions -contains $_.Extension.ToLowerInvariant()) { $scanFiles.Add($_) }
    else {
      $skippedFiles++
      $extension = $_.Extension.ToLowerInvariant()
      if (-not $extension) { $extension = '(none)' }
      $skippedExtensions[$extension] = [int]$skippedExtensions[$extension] + 1
    }
    Write-RunStatus 'Scanning' $scanFiles.Count 0 $_.Name
  }
$files = @($scanFiles.ToArray())
$totalFiles = $files.Count
$oriFiles = @($files | Where-Object Extension -eq '.ori')
if ($oriFiles.Count) { $files = @($files | Where-Object Extension -ne '.ori') }
Write-Audit 'ScanCompleted' @{ Selected=$totalFiles; Skipped=$skippedFiles; SkippedExtensions=$skippedExtensions }
Write-RunStatus 'Analyzing dates' 0 $totalFiles -Force

$actionsList = [System.Collections.ArrayList]::new()
$numbered = [System.Collections.Generic.List[object]]::new()
$plainFiles = [System.Collections.Generic.List[object]]::new()

if (-not $FastDateInference) {
  foreach ($file in $files) {
    [void]$actionsList.Add((New-Action -File $file -Date (Get-MediaDate $file)))
  }
} else {
Write-Warning 'Fast date inference assumes dates increase with file numbers. Unread interior dates may be misclassified.'
foreach ($file in $files) {
  Test-CancelRequested
  Write-RunStatus 'Grouping filenames' 0 $totalFiles $file.Name
  $info = Get-NumberedInfo $file
  if ($null -eq $info) {
    $plainFiles.Add($file)
  } else {
    $numbered.Add($info)
  }
}

foreach ($file in $plainFiles) {
  [void]$actionsList.Add((New-Action -File $file -Date (Get-MediaDate $file)))
}

$numbered |
  Group-Object GroupKey |
  ForEach-Object {
    $items = @($_.Group | Sort-Object Number, { $_.File.Name })
    $buckets = @(
      $items |
        Group-Object Number |
        Sort-Object { [int64]$_.Name } |
        ForEach-Object {
          [pscustomobject]@{
            Number = [int64]$_.Name
            Files = @($_.Group | ForEach-Object { $_.File } | Sort-Object Name)
          }
        }
    )

    $runStart = 0
    for ($i = 1; $i -le $buckets.Count; $i++) {
      $isEnd = $i -eq $buckets.Count
      $isBreak = -not $isEnd -and $buckets[$i].Number -ne ($buckets[$i - 1].Number + 1)

      if ($isEnd -or $isBreak) {
        $runEnd = $i - 1

        if ($runEnd -gt $runStart) {
          Add-InferredRangeActions -Buckets $buckets -Start $runStart -End $runEnd -Output $actionsList
        } else {
          foreach ($file in $buckets[$runStart].Files) {
            [void]$actionsList.Add((New-Action -File $file -Date (Get-MediaDate $file)))
          }
        }

        $runStart = $i
      }
    }
  }
}

if ($oriFiles.Count) {
  $photosByPath = @{}
  foreach ($action in $actionsList) {
    if ($action.File.Extension -in @('.orf','.jpg','.jpeg') -and $null -ne $action.Date) {
      $photosByPath[$action.File.FullName] = $action
    }
  }
  foreach ($file in $oriFiles) {
    $companion = $null
    foreach ($extension in @('.orf','.jpg','.jpeg')) {
      $companion = $photosByPath[[IO.Path]::ChangeExtension($file.FullName, $extension)]
      if ($companion) { break }
    }
    if ($companion) {
      [void]$actionsList.Add((New-Action -File $file -Date $companion.Date -CompanionPath $companion.File.FullName))
    } else {
      [void]$actionsList.Add((New-Action -File $file -Date (Get-MediaDate $file)))
    }
  }
}
$actions = @($actionsList | Sort-Object { $_.File.FullName })

if ($actions.Count -eq 0) {
  Write-Host "No photo or video files found."
  Write-RunStatus 'No media files'
  Write-Audit 'RunFinished' @{ Selected=0; Completed=0; Skipped=$skippedFiles; Mode=$requestedMode; Preview=[bool]$Preview }
  exit 0
}

$actions |
  Group-Object TargetFolder |
  Sort-Object Name |
  ForEach-Object {
    Write-Host ""
    Write-Host $_.Name
    $_.Group | Sort-Object { $_.File.Name } | ForEach-Object {
      $displayDate = 'Unknown-Date'
      if ($null -ne $_.Date) { $displayDate = $_.Date.ToString('yyyy-MM-dd HH:mm:ss') }
      Write-Host ("  {0}  ->  {1} [{2}]" -f $_.File.Name, $displayDate, $_.DateSource)
    }
  }

Write-Host ""
Write-Host "Selected $($actions.Count) file(s). Mode: $Mode"
Write-Host "Date reads: $directDateReads direct, $inferredDateReads inferred from continuous filename ranges."

$summary = $actions |
  Group-Object TargetFolder |
  Sort-Object Name
$totalBytes = ($actions | ForEach-Object { $_.File.Length } | Measure-Object -Sum).Sum
Write-RunStatus 'Classification ready' $actions.Count $actions.Count -Force

function Write-FolderSummary {
  param($Groups)

  Write-Host ""
  Write-Host "Folder summary:"
  foreach ($group in $Groups) {
    Write-Host ("  {0}  ({1} file(s))" -f $group.Name, $group.Count)
  }
}

if ($Preview) {
  Write-FolderSummary $summary
  Write-Host ""
  Write-Host "Preview only. No files were copied or moved."
  Write-RunStatus 'Preview complete' $actions.Count $actions.Count -Force
  Write-Audit 'PreviewCompleted' @{ Selected=$actions.Count; Skipped=$skippedFiles; Folders=@($summary | ForEach-Object { @{ Folder=$_.Name; Count=$_.Count } }) }
  exit 0
}

$transferWatch = [Diagnostics.Stopwatch]::StartNew()
$completedBytes = 0L
$completedFiles = 0
$priorTargets = @{}
if ($ResumeAudit) {
  foreach ($line in [IO.File]::ReadLines($ResumeAudit, [Text.Encoding]::UTF8)) {
    Test-CancelRequested
    $entry = $line | ConvertFrom-Json
    if ($entry.Event -in @('TransferCompleted','DuplicateKeptDestination','ResumeVerified')) {
      $priorTargets[$entry.Source] = $entry.Target
    }
  }
}
foreach ($action in $actions) {
  Test-CancelRequested
  Write-RunStatus 'Transferring' $completedFiles $actions.Count $action.File.Name
  if (-not (Test-Path -LiteralPath $action.TargetFolder -PathType Container)) {
    New-Item -ItemType Directory -Force -Path $action.TargetFolder | Out-Null
  }

  $originalTarget = Join-Path $action.TargetFolder $action.File.Name
  $previousTarget = $priorTargets[$action.File.FullName]
  if ($Mode -eq 'Copy' -and $previousTarget -and [IO.File]::Exists($previousTarget)) {
    if ((Get-Item -LiteralPath $previousTarget).Length -eq $action.File.Length -and
        (Get-FileHash -LiteralPath $previousTarget).Hash -eq (Get-FileHash -LiteralPath $action.File.FullName).Hash) {
      Write-Audit 'ResumeVerified' @{ Source=$action.File.FullName; Target=$previousTarget }
      $completedFiles++
      $completedBytes += $action.File.Length
      $completedFolders[$action.TargetFolder] = [int]$completedFolders[$action.TargetFolder] + 1
      continue
    }
  }
  if ([string]::Equals($originalTarget, $action.File.FullName, [StringComparison]::OrdinalIgnoreCase)) {
    Write-Audit 'AlreadyInDestination' @{ Source=$action.File.FullName; Target=$originalTarget }
  } else {
    $existing = Get-Item -LiteralPath $originalTarget -ErrorAction SilentlyContinue
    $duplicate = $false
    if ($existing -is [IO.FileInfo] -and $existing.Length -eq $action.File.Length) {
      # Keep the destination open without delete sharing while removing a duplicate.
      $destinationStream = [IO.File]::OpenRead($existing.FullName)
      try {
        $duplicate = (Get-FileHash -InputStream $destinationStream -Algorithm SHA256).Hash -eq
          (Get-FileHash -LiteralPath $action.File.FullName -Algorithm SHA256).Hash
        if ($duplicate) {
          Test-CancelRequested
          if ($Mode -eq 'Move') { [IO.File]::Delete($action.File.FullName) }
        }
      } finally { $destinationStream.Dispose() }
    }
    if ($duplicate) {
      Write-Audit 'DuplicateKeptDestination' @{ Source=$action.File.FullName; Target=$originalTarget; Mode=$requestedMode; SourceRemoved=($Mode -eq 'Move'); Algorithm='SHA256' }
    } else {
      $target = Get-SafeName -Folder $action.TargetFolder -FileName $action.File.Name

  $fileSize = $action.File.Length
  Write-Audit 'TransferStarted' @{ Source=$action.File.FullName; Target=$target; Mode=$Mode; Bytes=$fileSize }
  try {
    Invoke-FileTransfer -File $action.File -Target $target -TransferMode $Mode
    $targetInfo = Get-Item -LiteralPath $target -ErrorAction Stop
    if ($targetInfo.Length -ne $fileSize) { throw "Target size mismatch: $target" }
    if ($Mode -eq 'Move' -and [IO.File]::Exists($action.File.FullName)) { throw "Source still exists after move: $($action.File.FullName)" }
    $dateText = $null
    if ($null -ne $action.Date) { $dateText = $action.Date.ToString('yyyy-MM-dd HH:mm:ss') }
    Write-Audit 'TransferCompleted' @{ Source=$action.File.FullName; Target=$target; Mode=$Mode; Bytes=$fileSize; TargetVerified=$true; Date=$dateText; DateSource=$action.DateSource }
  } catch {
    Write-Audit 'TransferFailed' @{ Source=$action.File.FullName; Target=$target; Error=$_.Exception.ToString() }
    throw
  }
    }
  }
  $completedBytes += $action.File.Length
  $completedFiles++
  $completedFolders[$action.TargetFolder] = [int]$completedFolders[$action.TargetFolder] + 1
  Write-RunStatus 'Transferring' $completedFiles $actions.Count $action.File.Name
}

Write-Host ""
Write-Host "$Mode complete."
Write-Host "Skipped unsupported files: $skippedFiles. Source directories are retained."
if ($skippedFiles -gt 0) {
  $skippedExtensions.GetEnumerator() | Sort-Object Name | ForEach-Object { Write-Host ("  {0}: {1}" -f $_.Name,$_.Value) }
}
Write-FolderSummary $summary

if (-not [string]::IsNullOrWhiteSpace($stagingRoot) -and (Test-Path -LiteralPath $stagingRoot -PathType Container)) {
  Get-ChildItem -LiteralPath $stagingRoot -Directory -Recurse |
    Sort-Object { $_.FullName.Length } -Descending |
    ForEach-Object {
      if (@(Get-ChildItem -LiteralPath $_.FullName -Force).Count -eq 0) {
        [IO.Directory]::Delete($_.FullName)
      }
    }
  if (@(Get-ChildItem -LiteralPath $stagingRoot -Force).Count -eq 0) {
    [IO.Directory]::Delete($stagingRoot)
    Write-Host "Removed empty staging folder: $stagingRoot"
  } else {
    Write-Warning "Staging folder still contains files and was preserved: $stagingRoot"
  }
}
Write-RunStatus 'Complete' $completedFiles $actions.Count -Force
Write-Audit 'RunFinished' @{ Selected=$actions.Count; Completed=$completedFiles; Bytes=$completedBytes; Skipped=$skippedFiles; SkippedExtensions=$skippedExtensions; Mode=$requestedMode; Folders=@($summary | ForEach-Object { @{ Folder=$_.Name; Count=$_.Count } }) }
