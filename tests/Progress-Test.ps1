$ErrorActionPreference = 'Stop'
$worker = Join-Path (Split-Path $PSScriptRoot -Parent) 'CameraMediaSort.Worker.ps1'
$root = Join-Path ([IO.Path]::GetTempPath()) ('CameraMediaSort-progress-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)

function Assert-True($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
function Quote-PS([string]$Value) { return "'" + $Value.Replace("'","''") + "'" }
function Start-Worker([string]$Name,[string]$Source,[string]$Extra='') {
  $run = Join-Path $root $Name
  [void][IO.Directory]::CreateDirectory($run)
  $command = '& ' + (Quote-PS $worker) + ' -Source ' + (Quote-PS $Source) +
    ' -Destination ' + (Quote-PS (Join-Path $run 'output')) +
    ' -StatusFile ' + (Quote-PS (Join-Path $run 'state.json')) +
    ' -CancelFile ' + (Quote-PS (Join-Path $run 'stop')) +
    ' -LogFile ' + (Quote-PS (Join-Path $run 'log.txt')) + ' -Mode Copy ' + $Extra + '; exit $LASTEXITCODE'
  $info = New-Object Diagnostics.ProcessStartInfo
  $info.FileName = 'powershell.exe'
  $info.Arguments = '-NoProfile -STA -ExecutionPolicy Bypass -EncodedCommand ' +
    [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
  $info.UseShellExecute = $false; $info.CreateNoWindow = $true
  return @{ Process=[Diagnostics.Process]::Start($info); Run=$run }
}
function Wait-Stage($Run,[string]$Stage,[switch]$NeedStaging) {
  $watch = [Diagnostics.Stopwatch]::StartNew()
  while (-not $Run.Process.HasExited -and $watch.Elapsed.TotalSeconds -lt 40) {
    try {
      $state = [IO.File]::ReadAllText((Join-Path $Run.Run 'state.json')) | ConvertFrom-Json
      if ($state.Stage -eq $Stage -and (-not $NeedStaging -or $state.StagingRoot)) { return $state }
    } catch { }
    Start-Sleep -Milliseconds 5
  }
  throw "Stage '$Stage' not observed: $($Run.Run)"
}
function Stop-AndCheck($Run) {
  [IO.File]::WriteAllText((Join-Path $Run.Run 'stop'),'stop')
  if (-not $Run.Process.WaitForExit(15000)) {
    $Run.Process.Kill(); throw 'Worker did not stop in time'
  }
  Assert-True ($Run.Process.ExitCode -eq 2) "Unexpected stop exit code: $($Run.Process.ExitCode)"
  $state = [IO.File]::ReadAllText((Join-Path $Run.Run 'state.json')) | ConvertFrom-Json
  Assert-True ($state.Stage -eq 'Stopped') 'Missing stopped status'
  $Run.Process.Dispose()
  return $state
}

$source = Join-Path $root 'input'
[void][IO.Directory]::CreateDirectory($source)
foreach ($n in 1..2000) {
  [IO.File]::WriteAllBytes((Join-Path $source ('CAM_{0:D5}.jpg' -f $n)),[byte[]](1,2,3,4))
}
$run = Start-Worker 'cancel-analysis' $source
$null = Wait-Stage $run 'Analyzing dates'
$state = Stop-AndCheck $run
Assert-True (@(Get-ChildItem (Join-Path $run.Run 'output') -File -Recurse).Count -eq 0) 'Analysis cancellation transferred files'
Write-Output 'PASS: cancellation during classification leaves media untouched'

$run = Start-Worker 'cancel-transfer' $source
$null = Wait-Stage $run 'Transferring'
$state = Stop-AndCheck $run
$copied = @(Get-ChildItem (Join-Path $run.Run 'output') -File -Recurse)
Assert-True ($copied.Count -eq $state.Done -and $state.Done -lt 2000) 'Stopped file counts mismatch'
foreach ($file in $copied) { Assert-True ($file.Length -eq 4) 'Partial copied file' }
Assert-True (@(Get-ChildItem $source -File).Count -eq 2000) 'Copy cancellation removed sources'
Write-Output ('PASS: transfer cancellation at {0}/2000, completed files intact' -f $state.Done)

$roboSource = Join-Path $root 'locked-input'
[void][IO.Directory]::CreateDirectory($roboSource)
$lockedPath = Join-Path $roboSource 'locked.mp4'
[IO.File]::WriteAllBytes($lockedPath,[byte[]](5,6,7))
$lock = [IO.File]::Open($lockedPath,'Open','ReadWrite','None')
try {
  $run = Start-Worker 'cancel-robocopy' $roboSource '-UseRobocopy'
  $null = Wait-Stage $run 'Robocopy staging' -NeedStaging
  $state = Stop-AndCheck $run
  Assert-True ([IO.Directory]::Exists($state.StagingRoot)) 'Robocopy staging was not preserved'
} finally { $lock.Dispose() }
Write-Output 'PASS: robocopy cancellation terminates staging and preserves recovery directory'

$missingSource = Join-Path $root (([string][char]0x7167) + [char]0x7247 + " missing ' path")
$run = Start-Worker 'error-encoding' $missingSource
Assert-True ($run.Process.WaitForExit(15000)) 'Error worker timed out'
Assert-True ($run.Process.ExitCode -eq 1) 'Error worker did not report failure'
$bytes = [IO.File]::ReadAllBytes((Join-Path $run.Run 'log.txt'))
$utf8 = New-Object Text.UTF8Encoding($false,$true)
$log = $utf8.GetString($bytes)
Assert-True ($log.Contains($missingSource)) 'Unicode error path was corrupted'
Assert-True (-not $log.Contains([string][char]0)) 'Log contains mixed UTF-16 data'
$run.Process.Dispose()
Write-Output 'PASS: GUI worker failure log is valid UTF-8 and preserves Chinese paths'
Write-Output "Logs: $root"
