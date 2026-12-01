# Builds the Windows app and packages it into dist\:
#   Google+_Archive_Viewer-<version>-windows-x64.zip   (portable: unzip and run)
#   Google+_Archive_Viewer-<version>-setup.exe          (installer, if Inno Setup 6 is installed)
#
#   powershell -ExecutionPolicy Bypass -File windows\packaging\build_windows.ps1
#   powershell -ExecutionPolicy Bypass -File windows\packaging\build_windows.ps1 -NoBuild
#
# Needs Flutter with Windows desktop support (Visual Studio 2022 with
# "Desktop development with C++"). The first build downloads libmpv for video
# playback and PDFium for printing, so it needs internet access.
param([switch]$NoBuild)
$ErrorActionPreference = 'Stop'

$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $root

if (-not $NoBuild) {
  # A clean build: incremental release builds can keep a stale, tree-shaken
  # icon font, which leaves newly used icons blank.
  flutter clean | Out-Null
  flutter pub get | Out-Null
  flutter build windows --release
  if ($LASTEXITCODE -ne 0) { throw 'flutter build windows failed' }
}

$bundle = Join-Path $root 'build\windows\x64\runner\Release'
if (-not (Test-Path (Join-Path $bundle 'google-plus-viewer.exe'))) { throw "No build at $bundle" }

# The Visual C++ runtime the app needs; copied in so it runs on PCs that
# don't have the redistributable installed.
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
  $src = Join-Path "$env:WINDIR\System32" $dll
  if (Test-Path $src) { Copy-Item $src $bundle -Force } else { Write-Warning "$dll not found; the PC running the app needs the VC++ redistributable" }
}

$version = (Select-String -Path pubspec.yaml -Pattern '^version:\s*([^+\s]+)').Matches[0].Groups[1].Value
$dist = Join-Path $root 'dist'
New-Item -ItemType Directory -Force -Path $dist | Out-Null

$zip = Join-Path $dist "Google+_Archive_Viewer-$version-windows-x64.zip"
if (Test-Path $zip) { Remove-Item $zip }
Compress-Archive -Path (Join-Path $bundle '*') -DestinationPath $zip
Write-Host "Built $zip"

$iscc = @(
  "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
  "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
  "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($iscc) {
  & $iscc "/DAppVersion=$version" "/DBundleDir=$bundle" "/DOutDir=$dist" (Join-Path $PSScriptRoot 'google-plus-viewer.iss')
  if ($LASTEXITCODE -ne 0) { throw 'Inno Setup failed' }
  Write-Host "Built $(Join-Path $dist "Google+_Archive_Viewer-$version-setup.exe")"
} else {
  Write-Host 'Inno Setup 6 not found: skipped the installer (winget install JRSoftware.InnoSetup).'
}
