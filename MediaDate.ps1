function Convert-CaptureDate {
  param($Value)
  if ($Value -is [datetime]) {
    if ($Value.Year -ge 1900) { return $Value }
    return $null
  }
  if ($Value -is [datetimeoffset]) { return $Value.UtcDateTime }
  if ($Value -isnot [string]) { return $null }
  $clean = ($Value -replace '[\u200e\u200f\u202a-\u202e]', '').Trim()
  # A time or duration alone must never acquire today's date via TryParse.
  if ($clean -notmatch '\d{4}[-/:.]\d{1,2}[-/:.]\d{1,2}|\d{1,2}[-/.]\d{1,2}[-/.]\d{4}') { return $null }
  $date = [datetime]::MinValue
  [string[]]$formats = @('yyyy:MM:dd HH:mm:ss','yyyy-MM-dd','yyyy-MM-dd HH:mm:ss',
    'yyyy-MM-ddTHH:mm:ss','yyyy-MM-ddTHH:mm:ss.FFFFFFFK','M/d/yyyy h:mm:ss tt',
    'M/d/yyyy h:mm tt','M/d/yyyy H:mm:ss','M/d/yyyy H:mm','M/d/yyyy','yyyy/MM/dd HH:mm:ss')
  if ([datetime]::TryParseExact($clean, $formats, [Globalization.CultureInfo]::InvariantCulture,
      [Globalization.DateTimeStyles]::RoundtripKind, [ref]$date) -and $date.Year -ge 1900) { return $date }
  return $null
}

function Resolve-MediaDate {
  param(
    $Item,
    [string]$Extension,
    [datetime]$LastWriteTime,
    [ValidateSet('Unknown','LastWriteTime')][string]$MissingDatePolicy = 'Unknown',
    [TimeZoneInfo]$VideoTimeZone = [TimeZoneInfo]::Local
  )
  $property = 'System.Photo.DateTaken'
  if ($Extension.ToLowerInvariant() -in @('.mp4','.mov','.avi','.mkv','.mts','.m2ts','.mpg','.mpeg','.wmv')) {
    $property = 'System.Media.DateEncoded'
  }
  $raw = $null
  $readError = $null
  if ($null -ne $Item) {
    try { $raw = $Item.ExtendedProperty($property) } catch { $readError = $_.Exception.Message }
  }
  $date = Convert-CaptureDate $raw
  $source = 'Unknown'
  if ($null -ne $date) {
    $source = $property
    if ($property -eq 'System.Media.DateEncoded') {
      if ($date.Kind -eq [DateTimeKind]::Local) { $date = $date.ToUniversalTime() }
      $date = [TimeZoneInfo]::ConvertTimeFromUtc([datetime]::SpecifyKind($date,[DateTimeKind]::Utc), $VideoTimeZone)
    }
  } elseif ($MissingDatePolicy -eq 'LastWriteTime') {
    $date = $LastWriteTime
    $source = 'File.LastWriteTime'
  }
  [pscustomobject]@{
    Date = $date; Source = $source; Property = $property
    Raw = if ($raw -is [datetime]) { $raw.ToString('o') } else { [string]$raw }
    ReadError = $readError; VideoTimeZone = $VideoTimeZone.Id
  }
}
