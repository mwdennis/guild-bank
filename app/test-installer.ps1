# Installs, updates and uninstalls for real. Meant for GitHub's throwaway Windows machines: it
# removes any copy of Guild Bank Sync, and its settings, from the PC it runs on.
$ErrorActionPreference = "Stop"
if (-not $env:CI) { throw "Only run this on a throwaway machine: it deletes Guild Bank Sync's settings." }

$setup = "$PSScriptRoot\bin\GuildBankSync-Setup.exe"
$folder = "$env:LOCALAPPDATA\Programs\Guild Bank Sync"
$exe = "$folder\GuildBankSync.exe"
$shortcut = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Guild Bank Sync.lnk"
$settings = "$env:APPDATA\GuildBankSync"
$runKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"

function Check($what, $ok) { if (-not $ok) { throw "FAILED: $what" }; Write-Host "ok  $what" }
function Listed { Get-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*" | Where-Object DisplayName -eq "Guild Bank Sync" }
function Startup { (Get-ItemProperty $runKey).GuildBankSync }
function Running { Get-Process GuildBankSync -ErrorAction SilentlyContinue }
function Install($more) {
  $p = Start-Process $setup (@("/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART") + $more) -Wait -PassThru
  Check "setup finished without errors" ($p.ExitCode -eq 0)
}

Install @("/TASKS=startup")
Check "app is installed" (Test-Path $exe)
Check "Start menu entry" (Test-Path $shortcut)
Check "listed in Add/Remove Programs" ((Listed).UninstallString)
Check "starts with Windows" ((Startup) -eq "`"$exe`" --hidden")

Start-Process $exe
Start-Sleep 8
Check "app runs on Windows and stays open" (Running)
New-Item -ItemType Directory -Force $settings | Out-Null
Set-Content "$settings\settings.json" '{"Site":"https://guild.example.com"}'

Install @("/TASKS=startup")
Check "updating closed the running app" (-not (Running))
Check "updating kept the settings" (Test-Path "$settings\settings.json")
Check "still listed only once" (@(Listed).Count -eq 1)

Install @("/TASKS=")
Check "unticking Start with Windows is respected" ($null -eq (Startup))

Start-Process $exe
Start-Sleep 5
$uninstall = (Listed).UninstallString.Trim('"')
Start-Process $uninstall @("/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART") -Wait
for ($i = 0; $i -lt 20 -and (Test-Path $folder); $i++) { Start-Sleep 1 } # it finishes in the background
Check "uninstalling closed the app" (-not (Running))
Check "app folder removed" (-not (Test-Path $folder))
Check "Start menu entry removed" (-not (Test-Path $shortcut))
Check "no longer in Add/Remove Programs" (-not (Listed))
Check "settings removed" (-not (Test-Path $settings))
