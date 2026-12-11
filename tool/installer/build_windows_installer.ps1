param(
  [string]$Configuration = 'Release'
)

$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$App = Join-Path $Repo 'app'
$Release = Join-Path $App "build\windows\x64\runner\$Configuration"
$Build = Join-Path $App 'build\windows-installer'
$Dist = Join-Path $Repo 'dist\windows'
$Compiler = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$Icon = Join-Path $App 'windows\runner\resources\app_icon.ico'
$Source = Join-Path $PSScriptRoot 'WindowsSetup.cs'
$Payload = Join-Path $Build 'littlelaw-payload.zip'
$Uninstaller = Join-Path $Build 'LittleLaw.Uninstall.exe'
$Setup = Join-Path $Dist 'littlelaw-windows-x64-setup.exe'

foreach ($required in @(
  $Compiler,
  $Source,
  $Icon,
  (Join-Path $Release 'littlelaw.exe'),
  (Join-Path $Release 'flutter_windows.dll'),
  (Join-Path $Release 'data\flutter_assets\assets\audio\message.wav')
)) {
  if (-not (Test-Path -LiteralPath $required)) {
    throw "Required build input is missing: $required"
  }
}

New-Item -ItemType Directory -Force -Path $Build, $Dist | Out-Null
if (Test-Path -LiteralPath $Payload) {
  $resolvedPayload = (Resolve-Path -LiteralPath $Payload).Path
  if ($resolvedPayload -ne $Payload) { throw "Unexpected payload path: $resolvedPayload" }
  Remove-Item -LiteralPath $resolvedPayload -Force
}
Compress-Archive -Path (Join-Path $Release '*') -DestinationPath $Payload -CompressionLevel Optimal

$references = @(
  '/reference:System.dll',
  '/reference:System.Core.dll',
  '/reference:System.Drawing.dll',
  '/reference:System.Windows.Forms.dll',
  '/reference:System.IO.Compression.dll',
  '/reference:System.IO.Compression.FileSystem.dll'
)
$common = @('/nologo', '/target:winexe', '/platform:x64', '/optimize+', "/win32icon:$Icon") + $references

& $Compiler @common "/out:$Uninstaller" $Source
if ($LASTEXITCODE -ne 0) { throw "Uninstaller compilation failed: $LASTEXITCODE" }

& $Compiler @common "/out:$Setup" "/resource:$Payload,LittleLawSetupPayload" "/resource:$Uninstaller,LittleLawUninstallPayload" $Source
if ($LASTEXITCODE -ne 0) { throw "Setup compilation failed: $LASTEXITCODE" }

$hash = Get-FileHash -LiteralPath $Setup -Algorithm SHA256
$hashLine = "$($hash.Hash)  littlelaw-windows-x64-setup.exe"
Set-Content -LiteralPath "$Setup.sha256" -Value $hashLine -NoNewline -Encoding ascii
Get-Item -LiteralPath $Setup, "$Setup.sha256" | Select-Object FullName, Length
$hash
