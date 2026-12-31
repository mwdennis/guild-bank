# Builds the Windows app and its installer: app/bin/GuildBankSync-Setup.exe
param([string]$Version = "0.0.0")
$ErrorActionPreference = "Stop"

dotnet build $PSScriptRoot -c Release "-p:Version=$Version"
if ($LASTEXITCODE) { throw "The app didn't build." }

$iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
if (-not (Test-Path $iscc)) {
  choco install innosetup --yes --no-progress
  if ($LASTEXITCODE -or -not (Test-Path $iscc)) { throw "Inno Setup 6 is needed: https://jrsoftware.org/isdl.php" }
}
& $iscc /Qp "/DAppVersion=$Version" "$PSScriptRoot\installer.iss"
if ($LASTEXITCODE) { throw "The installer didn't build." }
