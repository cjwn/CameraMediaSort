param([switch]$CheckUI)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class CameraTaskbarProgress
{
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int SetCurrentProcessExplicitAppUserModelID(string appId);

    public static void RegisterApplication()
    {
        Marshal.ThrowExceptionForHR(SetCurrentProcessExplicitAppUserModelID("CameraMediaSort.Desktop"));
    }

    [DllImport("user32.dll")]
    public static extern bool DestroyIcon(IntPtr icon);

    [ComImport, Guid("EA1AFB91-9E28-4B86-90E9-9E9F8A5EEA84"),
     InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ITaskbarList3
    {
        void HrInit();
        void AddTab(IntPtr window);
        void DeleteTab(IntPtr window);
        void ActivateTab(IntPtr window);
        void SetActiveAlt(IntPtr window);
        void MarkFullscreenWindow(IntPtr window, [MarshalAs(UnmanagedType.Bool)] bool fullscreen);
        void SetProgressValue(IntPtr window, ulong completed, ulong total);
        void SetProgressState(IntPtr window, uint state);
    }

    private static ITaskbarList3 taskbar;

    public static void Update(IntPtr window, uint state, uint percent)
    {
        try
        {
            if (taskbar == null)
            {
                var type = Type.GetTypeFromCLSID(new Guid("56FDF344-FD6D-11D0-958A-006097C9A090"));
                var instance = (ITaskbarList3)Activator.CreateInstance(type);
                instance.HrInit();
                taskbar = instance;
            }
            taskbar.SetProgressState(window, state);
            if (state == 2) taskbar.SetProgressValue(window, percent, 100);
        }
        catch (COMException) { taskbar = null; }
        catch (InvalidCastException) { }
    }
}
'@
[CameraTaskbarProgress]::RegisterApplication()

$enginePath = Join-Path $PSScriptRoot 'CameraMediaSort.Worker.ps1'
$form = New-Object Windows.Forms.Form
function New-SdIcon([int]$Percent = -1, [int]$Offset = 0, [string]$Remaining = '') {
$iconBitmap = [Drawing.Bitmap]::new(32, 32)
$iconGraphics = [Drawing.Graphics]::FromImage($iconBitmap)
try {
  $iconGraphics.SmoothingMode = 'AntiAlias'
  $outline = [Drawing.Point[]]@(
    [Drawing.Point]::new(5, 9), [Drawing.Point]::new(12, 2),
    [Drawing.Point]::new(27, 2), [Drawing.Point]::new(27, 30),
    [Drawing.Point]::new(5, 30)
  )
  $iconGraphics.FillPolygon([Drawing.Brushes]::DarkSlateGray, $outline)
  foreach ($x in @(12, 16, 20, 24)) {
    $iconGraphics.FillRectangle([Drawing.Brushes]::Gold, $x, 5, 2, 7)
  }
  $iconGraphics.FillRectangle([Drawing.Brushes]::WhiteSmoke, 8, 16, 16, 10)
  if ($Percent -ne -1) {
    $iconGraphics.FillRectangle([Drawing.Brushes]::Black, 6, 21, 20, 8)
    if ($Percent -eq -2) {
      $iconGraphics.FillRectangle([Drawing.Brushes]::SpringGreen, (7 + $Offset), 22, 5, 6)
    } elseif ($Percent -gt 0) {
      $width = [math]::Max(1, [int][math]::Floor(18 * $Percent / 100))
      $iconGraphics.FillRectangle([Drawing.Brushes]::SpringGreen, 7, 22, $width, 6)
    }
  }
  if ($Remaining) {
    $timerFont = [Drawing.Font]::new('Arial', 16, [Drawing.FontStyle]::Bold, [Drawing.GraphicsUnit]::Pixel)
    $textFormat = [Drawing.StringFormat]::GenericTypographic
    try {
      $iconGraphics.FillRectangle([Drawing.Brushes]::Black, 0, 0, 32, 16)
      $bounds = $iconGraphics.MeasureString($Remaining, $timerFont, [Drawing.PointF]::Empty, $textFormat)
      $iconGraphics.SetClip([Drawing.Rectangle]::new(0, 0, 32, 16))
      $iconGraphics.ScaleTransform(31 / $bounds.Width, 16 / $bounds.Height)
      $iconGraphics.DrawString($Remaining, $timerFont, [Drawing.Brushes]::White, [single]0.5, [single]0, $textFormat)
    } finally { $textFormat.Dispose(); $timerFont.Dispose() }
  }
  $iconHandle = $iconBitmap.GetHicon()
  try { return [Drawing.Icon]::FromHandle($iconHandle).Clone() }
  finally { [void][CameraTaskbarProgress]::DestroyIcon($iconHandle) }
} finally {
  $iconGraphics.Dispose()
  $iconBitmap.Dispose()
}
}

function Update-SdIcon([int]$Percent, [int]$Offset = 0, [string]$Remaining = '') {
  $key = "$Percent/$Offset/$Remaining"
  if ($script:iconKey -eq $key) { return }
  $previousIcon = $script:formIcon
  $script:formIcon = New-SdIcon $Percent $Offset $Remaining
  $form.Icon = $script:formIcon
  $script:iconKey = $key
  if ($previousIcon) { $previousIcon.Dispose() }
}
Update-SdIcon -1
$form.Text = 'CameraMediaSort'
$form.ClientSize = New-Object Drawing.Size(820, 650)
$form.MinimumSize = New-Object Drawing.Size(740, 600)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object Drawing.Font('Segoe UI', 10)
$layout = New-Object Windows.Forms.TableLayoutPanel
$layout.Dock = 'Fill'
$layout.Padding = 12
$layout.ColumnCount = 3
$layout.RowCount = 9
[void]$layout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', 105)))
[void]$layout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
[void]$layout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', 95)))
foreach ($height in @(36,36,70,42,50,24)) {
  [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', $height)))
}
[void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 55)))
[void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', 28)))
[void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 45)))
$form.Controls.Add($layout)

function Add-PathRow($caption, $row) {
  $label = New-Object Windows.Forms.Label
  $label.Text = $caption; $label.Dock = 'Fill'; $label.TextAlign = 'MiddleLeft'
  $box = New-Object Windows.Forms.TextBox
  $box.Dock = 'Fill'; $box.AllowDrop = $true
  $box.Add_DragEnter({ if (-not $this.ReadOnly -and $_.Data.GetDataPresent('FileDrop')) { $_.Effect = 'Copy' } })
  $box.Add_DragDrop({ if (-not $this.ReadOnly) { $this.Text = @($_.Data.GetData('FileDrop'))[0] } })
  $button = New-Object Windows.Forms.Button
  $button.Text = 'Browse...'; $button.Dock = 'Fill'; $button.Tag = $box
  $button.Add_Click({
    $dialog = New-Object Windows.Forms.FolderBrowserDialog
    $dialog.SelectedPath = $this.Tag.Text
    if ($dialog.ShowDialog() -eq 'OK') { $this.Tag.Text = $dialog.SelectedPath }
    $dialog.Dispose()
  })
  $layout.Controls.Add($label, 0, $row)
  $layout.Controls.Add($box, 1, $row)
  $layout.Controls.Add($button, 2, $row)
  return $box
}
$sourceBox = Add-PathRow 'Source' 0
foreach ($drive in ([IO.DriveInfo]::GetDrives() | Sort-Object Name -Descending)) {
  if ($drive.DriveType -notin @('Removable','Fixed')) { continue }
  $dcim = Join-Path $drive.Name 'DCIM'
  if ([IO.Directory]::Exists($dcim)) { $sourceBox.Text = $dcim; break }
}
$destBox = Add-PathRow 'Destination' 1
$options = New-Object Windows.Forms.FlowLayoutPanel
$options.Dock = 'Fill'
$move = New-Object Windows.Forms.RadioButton
$move.Text = 'Move'; $move.Checked = $true; $move.AutoSize = $true
$copy = New-Object Windows.Forms.RadioButton
$copy.Text = 'Copy'; $copy.AutoSize = $true
$recursive = New-Object Windows.Forms.CheckBox
$recursive.Text = 'Subfolders'; $recursive.Checked = $true; $recursive.AutoSize = $true
$robo = New-Object Windows.Forms.CheckBox
$robo.Text = 'Robocopy staging'; $robo.AutoSize = $true
$dateFallback = New-Object Windows.Forms.CheckBox
$dateFallback.Text = 'Use modified time if date missing'; $dateFallback.AutoSize = $true
$fastDates = New-Object Windows.Forms.CheckBox
$fastDates.Text = 'Fast date inference'; $fastDates.AutoSize = $true; $fastDates.Checked = $true
$options.Controls.AddRange(@($move,$copy,$recursive,$robo,$dateFallback,$fastDates))
$layout.Controls.Add($options,0,2); $layout.SetColumnSpan($options,3)
$buttons = New-Object Windows.Forms.FlowLayoutPanel
$buttons.Dock = 'Fill'
$preview = New-Object Windows.Forms.Button
$preview.Text = 'Preview'; $preview.Width = 110
$run = New-Object Windows.Forms.Button
$run.Text = 'Start'; $run.Width = 110
$stop = New-Object Windows.Forms.Button
$stop.Text = 'Stop'; $stop.Width = 110; $stop.Enabled = $false
$openLogs = New-Object Windows.Forms.Button
$openLogs.Text = 'Open logs'; $openLogs.Width = 110
$resume = New-Object Windows.Forms.Button
$resume.Text = 'Resume'; $resume.Width = 110
$buttons.Controls.AddRange(@($preview,$run,$stop,$resume,$openLogs))
$script:logRoot = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'CameraMediaSort\Logs'
$checkpointPath = Join-Path $script:logRoot 'resume.json'
$resume.Enabled = [IO.File]::Exists($checkpointPath)
$openLogs.Add_Click({
  $path = $script:logRoot
  if ($script:runFolder) { $path = $script:runFolder }
  [void][IO.Directory]::CreateDirectory($path)
  Start-Process -FilePath explorer.exe -ArgumentList ('"' + $path + '"')
})
$layout.Controls.Add($buttons,0,3); $layout.SetColumnSpan($buttons,3)
$status = New-Object Windows.Forms.Label
$status.Text = 'Ready'; $status.Dock = 'Fill'; $status.AutoEllipsis = $true
$layout.Controls.Add($status,0,4); $layout.SetColumnSpan($status,3)
$progress = New-Object Windows.Forms.ProgressBar
$progress.Dock = 'Fill'
$layout.Controls.Add($progress,0,5); $layout.SetColumnSpan($progress,3)
$grid = New-Object Windows.Forms.DataGridView
$grid.Dock = 'Fill'; $grid.ReadOnly = $true; $grid.AllowUserToAddRows = $false
$grid.AllowUserToDeleteRows = $false; $grid.RowHeadersVisible = $false
$grid.BackgroundColor = [Drawing.Color]::White
$grid.SelectionMode = 'FullRowSelect'
$grid.MultiSelect = $false
[void]$grid.Columns.Add('Folder','Date folder')
[void]$grid.Columns.Add('Count','Planned')
[void]$grid.Columns.Add('Completed','Completed')
$grid.Columns[0].AutoSizeMode = 'Fill'; $grid.Columns[1].Width = 75; $grid.Columns[2].Width = 90
$layout.Controls.Add($grid,0,6); $layout.SetColumnSpan($grid,3)
$logTitle = New-Object Windows.Forms.Label
$logTitle.Text = 'Details'; $logTitle.Dock = 'Fill'
$layout.Controls.Add($logTitle,0,7); $layout.SetColumnSpan($logTitle,3)
$logBox = New-Object Windows.Forms.TextBox
$logBox.Multiline = $true; $logBox.ReadOnly = $true; $logBox.ScrollBars = 'Both'
$logBox.WordWrap = $false; $logBox.Dock = 'Fill'
$layout.Controls.Add($logBox,0,8); $layout.SetColumnSpan($logBox,3)
$script:worker = $null
$script:previewFiles = $null
$script:previewAuditPath = $null
$script:lastFolders = ''
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 400

function Show-PreviewFiles([string]$Folder) {
  if ($null -eq $script:previewFiles) {
    $byFolder = @{}
    foreach ($line in [IO.File]::ReadLines($script:previewAuditPath, [Text.Encoding]::UTF8)) {
      $entry = $line | ConvertFrom-Json
      if ($entry.Event -ne 'Classification') { continue }
      if (-not $byFolder.ContainsKey($entry.TargetFolder)) {
        $byFolder[$entry.TargetFolder] = [System.Collections.Generic.List[object]]::new()
      }
      $byFolder[$entry.TargetFolder].Add($entry)
    }
    $script:previewFiles = $byFolder
  }

  $entries = @($script:previewFiles[$Folder] | Sort-Object Source)
  $dialog = New-Object Windows.Forms.Form
  $dialog.Text = 'Preview: {0} ({1} files)' -f $Folder, $entries.Count
  $dialog.StartPosition = 'CenterParent'
  $dialog.ClientSize = New-Object Drawing.Size(900, 460)
  $dialog.MinimumSize = New-Object Drawing.Size(620, 340)
  $dialog.Font = $form.Font
  $filesGrid = New-Object Windows.Forms.DataGridView
  $filesGrid.Dock = 'Fill'
  $filesGrid.ReadOnly = $true
  $filesGrid.AllowUserToAddRows = $false
  $filesGrid.AllowUserToDeleteRows = $false
  $filesGrid.RowHeadersVisible = $false
  $filesGrid.BackgroundColor = [Drawing.Color]::White
  [void]$filesGrid.Columns.Add('Name', 'File name')
  [void]$filesGrid.Columns.Add('Source', 'Source path')
  $filesGrid.Columns[0].Width = 245
  $filesGrid.Columns[1].AutoSizeMode = 'Fill'
  foreach ($entry in $entries) {
    [void]$filesGrid.Rows.Add([IO.Path]::GetFileName($entry.Source), [string]$entry.Source)
  }
  $dialog.Controls.Add($filesGrid)
  try { [void]$dialog.ShowDialog($form) } finally { $dialog.Dispose() }
}

$grid.Add_CellDoubleClick({
  param($sender, $eventArgs)
  if ($eventArgs.RowIndex -lt 0 -or -not $script:previewAuditPath) { return }
  $folder = [string]$sender.Rows[$eventArgs.RowIndex].Cells['Folder'].Value
  try { Show-PreviewFiles $folder } catch {
    [void][Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, 'Unable to open preview files')
  }
})

function Get-SourceVolume([string]$Path) {
  $root = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Path))
  if ($root -notmatch '^[A-Za-z]:\\$') { return $null }
  $drive = $root.Substring(0,2)
  return (Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$drive'" -ErrorAction Stop).VolumeSerialNumber
}

function Start-Sort([bool]$isPreview, $checkpoint = $null) {
  if (-not (Test-Path -LiteralPath $sourceBox.Text -PathType Container) -or -not $destBox.Text.Trim()) {
    [void][Windows.Forms.MessageBox]::Show('Choose a source folder and destination.', 'CameraMediaSort'); return
  }
  if (-not $isPreview -and $move.Checked) {
    if ([Windows.Forms.MessageBox]::Show('Move files out of the source folder?','Confirm move','YesNo','Warning') -ne 'Yes') { return }
  }
  $script:runFolder = Join-Path $script:logRoot ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N'))
  [void][IO.Directory]::CreateDirectory($runFolder)
  $script:statePath = Join-Path $runFolder 'status.json'
  $script:logPath = Join-Path $runFolder 'details.log'
  $script:checkpointRun = $false
  if (-not $isPreview -and -not $robo.Checked) {
    $sourcePath = (Get-Item -LiteralPath $sourceBox.Text).FullName
    $serial = Get-SourceVolume $sourcePath
    if ($serial) {
      if (-not $checkpoint) {
        $checkpoint = @{
          Source=$sourcePath; Destination=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($destBox.Text)
          Serial=$serial; Copy=$copy.Checked; Recurse=$recursive.Checked
          Fallback=$dateFallback.Checked; Fast=$fastDates.Checked
          Audit=(Join-Path $runFolder 'events.jsonl')
        }
        [IO.File]::WriteAllText($checkpointPath, ($checkpoint | ConvertTo-Json))
      }
      $script:checkpointRun = $true
    }
  }
  $script:cancelPath = Join-Path $runFolder 'stop.request'
  $script:stopRequested = $false
  $script:runWatch = [Diagnostics.Stopwatch]::StartNew()
  $script:etaStage = ''
  $command = "& '" + $enginePath.Replace("'","''") + "' -Source '" + $sourceBox.Text.Replace("'","''") + "' -Destination '" + $destBox.Text.Replace("'","''") + "' -StatusFile '" + $statePath.Replace("'","''") + "' -CancelFile '" + $cancelPath.Replace("'","''") + "' -LogFile '" + $logPath.Replace("'","''") + "' -Mode "
  if ($copy.Checked) { $command += 'Copy' } else { $command += 'Move' }
  if ($recursive.Checked) { $command += ' -Recurse' }
  if ($robo.Checked) { $command += ' -UseRobocopy' }
  if ($dateFallback.Checked) { $command += ' -MissingDatePolicy LastWriteTime' }
  if (-not $fastDates.Checked) { $command += ' -FastDateInference:$false' }
  if ($checkpoint -and [IO.File]::Exists($checkpoint.Audit)) {
    $command += " -ResumeAudit '" + $checkpoint.Audit.Replace("'","''") + "'"
  }
  if ($isPreview) { $command += ' -Preview' }
  $command += '; exit $LASTEXITCODE'
  $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
  $info = New-Object Diagnostics.ProcessStartInfo
  $info.FileName = 'powershell.exe'
  $info.Arguments = '-NoProfile -STA -ExecutionPolicy Bypass -EncodedCommand ' + $encoded
  $info.UseShellExecute = $false; $info.CreateNoWindow = $true
  $script:worker = [Diagnostics.Process]::Start($info)
  $preview.Enabled = $false; $run.Enabled = $false; $options.Enabled = $false
  $resume.Enabled = $false
  $stop.Enabled = $true
  $sourceBox.ReadOnly = $true; $destBox.ReadOnly = $true
  $layout.GetControlFromPosition(2,0).Enabled = $false
  $layout.GetControlFromPosition(2,1).Enabled = $false
  $grid.Rows.Clear(); $script:lastFolders = ''; $logBox.Clear()
  $script:previewAuditPath = $null
  $script:previewFiles = $null
  $status.Text = 'Scanning...'; $progress.Style = 'Marquee'
  [CameraTaskbarProgress]::Update($form.Handle, 1, 0)
  Update-SdIcon -2 0 '--:--'
  $timer.Start()
}
$preview.Add_Click({ Start-Sort $true })
$run.Add_Click({ Start-Sort $false })
$resume.Add_Click({
  try {
    $checkpoint = [IO.File]::ReadAllText($checkpointPath) | ConvertFrom-Json
    if (-not [IO.Directory]::Exists($checkpoint.Source) -or
        (Get-SourceVolume $checkpoint.Source) -ne $checkpoint.Serial) {
      throw "Reconnect the original source volume at $($checkpoint.Source)."
    }
    $sourceBox.Text = $checkpoint.Source; $destBox.Text = $checkpoint.Destination
    $copy.Checked = $checkpoint.Copy; $move.Checked = -not $checkpoint.Copy
    $recursive.Checked = $checkpoint.Recurse; $robo.Checked = $false
    $dateFallback.Checked = $checkpoint.Fallback; $fastDates.Checked = $checkpoint.Fast
    Start-Sort $false $checkpoint
  } catch {
    [void][Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, 'Resume unavailable')
  }
})
$stop.Add_Click({
  $message = 'Finish the current file, then stop? Completed files will remain in the destination.'
  if ($robo.Checked) {
    $message = 'Stop this task? During robocopy staging the current copy may be interrupted. Staging files will be preserved.'
  }
  if ([Windows.Forms.MessageBox]::Show($message,'Stop task','YesNo','Question') -ne 'Yes') { return }
  [IO.File]::WriteAllText($cancelPath, 'stop')
  $script:stopRequested = $true
  $stop.Enabled = $false
  $status.Text = 'Stopping... waiting for the current operation to finish.'
})
$timer.Add_Tick({
  try {
    if (Test-Path -LiteralPath $statePath) {
      $stateStream = [IO.File]::Open($statePath, 'Open', 'Read', ('ReadWrite, Delete' -as [IO.FileShare]))
      $stateReader = [IO.StreamReader]::new($stateStream)
      try { $state = $stateReader.ReadToEnd() | ConvertFrom-Json } finally { $stateReader.Dispose() }
      $elapsed = [int]$runWatch.Elapsed.TotalSeconds
      $status.Text = '{0} | {1}/{2} | date reads: {3} | {4}s elapsed{5}{6}' -f $state.Stage,$state.Done,$state.Total,$state.DateReads,$elapsed,[Environment]::NewLine,$state.CurrentFile
      if ($state.Stage -eq 'Scanning') {
        $status.Text = 'Scanning: {0} media files found | {1}s elapsed{2}{3}' -f $state.Done,$elapsed,[Environment]::NewLine,$state.CurrentFile
      }
      if ($state.Stage -in @('Transferring','Complete','Stopped')) {
        $status.Text = '{0} | {1} | {2}/{3} files | {4:N1}/{5:N1} MB | {6} MB/s (logical){7}{8}' -f $state.Stage,$state.Mode,$state.Done,$state.Total,($state.CompletedBytes/1MB),($state.TotalBytes/1MB),$state.MBps,[Environment]::NewLine,$state.CurrentFile
        if ($state.Stage -eq 'Complete') {
          $status.Text = '{0} complete: {1}/{2} files; skipped: {3}. Source folders retained.{4}{5}' -f $state.Mode,$state.Done,$state.Total,$state.SkippedFiles,[Environment]::NewLine,$state.Destination
        }
      }
      if ($stopRequested -and $state.Stage -notin @('Complete','Stopped','Failed')) {
        $status.Text = 'Stopping... waiting for the current operation to finish.'
      }
      if ($state.Total -gt 0 -and $state.Stage -notin @('Scanning','Robocopy staging','Grouping filenames')) {
        $progress.Style = 'Continuous'
        $progress.Value = [math]::Min(100,[int](100 * $state.Done / $state.Total))
      } else { $progress.Style = 'Marquee' }
      if ($progress.Style -eq 'Marquee') {
        [CameraTaskbarProgress]::Update($form.Handle, 1, 0)
        Update-SdIcon -2 ([int][math]::Floor($runWatch.ElapsedMilliseconds / 400) % 14) '--:--'
      } else {
        [CameraTaskbarProgress]::Update($form.Handle, 2, $progress.Value)
        $remaining = '--:--'
        if ($state.Stage -in @('Analyzing dates','Transferring')) {
          if ($script:etaStage -ne $state.Stage) {
            $script:etaStage = $state.Stage
            $script:etaStart = $runWatch.Elapsed.TotalSeconds
            $script:etaStartCount = $state.Done
          }
          $seconds = $runWatch.Elapsed.TotalSeconds - $script:etaStart
          $processed = $state.Done - $script:etaStartCount
          if ($seconds -ge 2 -and $processed -gt 0) {
            $left = [long][math]::Ceiling($seconds * ($state.Total - $state.Done) / $processed)
            $remaining = '{0:00}:{1:00}' -f [long][math]::Floor($left / 60), ($left % 60)
          }
        }
        Update-SdIcon $progress.Value 0 $remaining
      }
      if ($state.Stage -in @('Scanning','Robocopy staging','Grouping filenames','Analyzing dates','Transferring')) {
        if ($progress.Style -eq 'Marquee') { $remaining = '--:--' }
        $status.Text = "ETA $remaining | " + $status.Text
      }
      $folderJson = ConvertTo-Json -InputObject @($state.Folders) -Compress
      if ($folderJson -ne $lastFolders) {
        $grid.Rows.Clear()
        foreach ($entry in $state.Folders) { [void]$grid.Rows.Add($entry.Folder,[string]$entry.Count,[string]$entry.Completed) }
        $script:lastFolders = $folderJson
      }
    }
    if (Test-Path -LiteralPath $logPath) {
      $content = (Get-Content -LiteralPath $logPath -Encoding UTF8 -Tail 120) -join [Environment]::NewLine
      if ($state.RobocopyLog -and (Test-Path -LiteralPath $state.RobocopyLog)) {
        $content += [Environment]::NewLine + ((Get-Content -LiteralPath $state.RobocopyLog -Encoding Unicode -Tail 80) -join [Environment]::NewLine)
      }
      if ($logBox.Text -ne $content) { $logBox.Text = $content; $logBox.SelectionStart = $logBox.TextLength; $logBox.ScrollToCaret() }
    }
  } catch { }
  if ($worker.HasExited) {
    $timer.Stop(); $progress.Style = 'Continuous'
    [CameraTaskbarProgress]::Update($form.Handle, 0, 0)
    Update-SdIcon -1
    if ($script:checkpointRun -and $worker.ExitCode -eq 0 -and $state.Stage -in @('Complete','No media files')) {
      [IO.File]::Delete($checkpointPath)
    }
    $resume.Enabled = [IO.File]::Exists($checkpointPath)
    if ($worker.ExitCode -eq 0 -and $state.Stage -eq 'Preview complete') {
      $script:previewAuditPath = $state.AuditFile
      $status.Text = 'Preview complete | Double-click a date row to view its files.'
    }
    if ($worker.ExitCode -eq 2) {
      $status.Text = 'Stopped. Completed: {0}; remaining: {1}. Log: {2}' -f $state.Done,([math]::Max(0,$state.Total-$state.Done)),$logPath
      if ($state.StagingRoot) {
        $status.Text = 'Stopped. Check source, staging and date folders before resuming.' + [Environment]::NewLine + 'Preserved staging: ' + $state.StagingRoot
      }
    } elseif ($worker.ExitCode -ne 0) { $status.Text = 'Failed. See details. Log: ' + $logPath }
    $preview.Enabled = $true; $run.Enabled = $true; $options.Enabled = $true
    $sourceBox.ReadOnly = $false; $destBox.ReadOnly = $false
    $layout.GetControlFromPosition(2,0).Enabled = $true
    $layout.GetControlFromPosition(2,1).Enabled = $true
    $stop.Enabled = $false
    $worker.Dispose(); $script:worker = $null
  }
})
$form.Add_FormClosing({
  if ($script:worker -and -not $script:worker.HasExited) {
    $_.Cancel = $true
    [void][Windows.Forms.MessageBox]::Show('A task is running. Wait for it to finish before closing.', 'CameraMediaSort')
  }
})
if ($CheckUI) {
  $form.CreateControl()
  Update-SdIcon -2 6
  Update-SdIcon 50 0 '01:23'
  Update-SdIcon -1
  [CameraTaskbarProgress]::Update($form.Handle, 2, 50)
  [CameraTaskbarProgress]::Update($form.Handle, 0, 0)
  $layout.PerformLayout()
  Write-Output ('UI ready: {0} controls, {1} columns' -f $layout.Controls.Count, $grid.Columns.Count)
} else {
  [void]$form.ShowDialog()
}
$timer.Dispose(); $form.Dispose()
$formIcon.Dispose()
