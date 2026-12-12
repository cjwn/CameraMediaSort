param([string]$OutputName = 'CameraMediaSort.exe')

$ErrorActionPreference = 'Stop'
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $compiler -PathType Leaf)) {
  throw 'The .NET Framework C# compiler was not found.'
}
$outputFolder = Join-Path $PSScriptRoot 'dist'
[void][IO.Directory]::CreateDirectory($outputFolder)
$exe = Join-Path $outputFolder $OutputName
$compilerArguments = @('/nologo', '/target:winexe', '/platform:anycpu', '/optimize+',
  '/reference:System.Windows.Forms.dll', "/out:$exe")
foreach ($name in @('CameraMediaSort.ps1','CameraMediaSort.Worker.ps1','Sort-MediaByDate.ps1','MediaDate.ps1')) {
  $compilerArguments += '/resource:{0},{1}' -f (Join-Path $PSScriptRoot $name), $name
}
& $compiler @compilerArguments (Join-Path $PSScriptRoot 'build\PortableLauncher.cs')
if ($LASTEXITCODE -ne 0) { throw "Build failed with exit code $LASTEXITCODE." }
Get-Item -LiteralPath $exe
