# Builds everything for a release: the Windows host, its installer (if Inno
# Setup is installed), and per-architecture Android APKs. Output goes to dist\.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dist = Join-Path $root 'dist'
New-Item -ItemType Directory -Force $dist | Out-Null

Push-Location (Join-Path $root 'host_windows')
flutter build windows --release
Pop-Location

$iscc = @(
  (Get-Command iscc -ErrorAction SilentlyContinue).Source,
  "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
  "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if ($iscc) {
  & $iscc (Join-Path $root 'installer\mousely.iss')
} else {
  Write-Warning 'Inno Setup not found; skipping the installer. Install it from https://jrsoftware.org/isinfo.php'
}

Push-Location (Join-Path $root 'app_android')
flutter build apk --release --split-per-abi
Copy-Item build\app\outputs\flutter-apk\app-*-release.apk $dist -Force
Pop-Location

Write-Host "Done. See $dist"
