$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$Version = ([xml](Get-Content "$Root/windows/Strela/Strela.csproj")).Project.PropertyGroup.Version
$ScratchBase = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }
$TestRoot = Join-Path (Join-Path $ScratchBase 'strela-windows-test') ([Guid]::NewGuid().ToString('N'))
function UserChoices {
    $Choices = [ordered]@{}
    foreach ($Key in @('Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.torrent\UserChoice',
        'Software\Microsoft\Windows\Shell\Associations\UrlAssociations\magnet\UserChoice')) {
        $Item = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($Key)
        $Choices[$Key] = if ($Item) { $Item.GetValue('ProgId'); $Item.Dispose() } else { '' }
    }
    return ($Choices | ConvertTo-Json -Compress)
}
$DefaultsBefore = UserChoices
$InstallDir = Join-Path $TestRoot 'installed app'
$env:STRELA_OFFLINE = '1'
$env:STRELA_DATA_DIR = Join-Path $TestRoot 'data'
$env:STRELA_DOWNLOAD_DIR = Join-Path $TestRoot 'downloads'
New-Item -ItemType Directory -Force $TestRoot | Out-Null
$Installer = Join-Path $Root "build/windows/Strela-$Version-windows-x64-setup.exe"
$Setup = Start-Process $Installer -ArgumentList @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/TASKS=registerlinks,desktopicon', "/DIR=`"$InstallDir`"", "/LOG=`"$TestRoot/setup.log`"") -PassThru -Wait
if ($Setup.ExitCode -ne 0) { throw "Installer exit $($Setup.ExitCode)" }
if (-not (Test-Path "$InstallDir/Strela.exe") -or -not (Test-Path "$InstallDir/strela_core.dll")) { throw 'Installed app or engine missing.' }
if (-not (Test-Path "$InstallDir/coreclr.dll")) { throw '.NET runtime was not bundled.' }
$Command = (Get-Item 'HKCU:\Software\Classes\Strela.Torrent\shell\open\command').GetValue('')
if ($Command -ne "`"$InstallDir\Strela.exe`" `"%1`"") { throw "File association quoting is wrong: $Command" }
$MagnetCommand = (Get-Item 'HKCU:\Software\Classes\Strela.Magnet\shell\open\command').GetValue('')
if ($MagnetCommand -ne "`"$InstallDir\Strela.exe`" `"%1`"") { throw "Magnet association quoting is wrong: $MagnetCommand" }
if ((Get-Item 'HKCU:\Software\Strela\Capabilities\URLAssociations').GetValue('magnet') -ne 'Strela.Magnet') { throw 'Magnet capability missing.' }
if ((UserChoices) -ne $DefaultsBefore) { throw 'Installer changed the user default applications.' }
$env:STRELA_TEST_CLI = Join-Path $Root 'target/x86_64-pc-windows-msvc/release/strela-cli.exe'
$App = Start-Process "$InstallDir/Strela.exe" -ArgumentList '--smoke-test' -PassThru -RedirectStandardOutput "$TestRoot/stdout.log" -RedirectStandardError "$TestRoot/stderr.log"
if (-not $App.WaitForExit(90000)) { $App.Kill(); throw 'Smoke test timed out.' }
$App.Refresh()
Write-Output "Installed executable exit code: $($App.ExitCode)"
if (-not (Test-Path "$env:STRELA_DATA_DIR/result.json")) {
    Get-Content "$TestRoot/stderr.log" -ErrorAction SilentlyContinue
    Get-WinEvent -FilterHashtable @{ LogName='Application'; StartTime=(Get-Date).AddMinutes(-4) } -MaxEvents 20 -ErrorAction SilentlyContinue |
        Where-Object { $_.Id -in 1000,1026,1001 } | Format-List Id,Message
    throw 'The installed app exited before reporting a test result.'
}
Get-Content "$env:STRELA_DATA_DIR/result.json"
if ($App.ExitCode -ne 0) { throw "App smoke test exit $($App.ExitCode)" }
Copy-Item "$env:STRELA_DATA_DIR/windows-ui*.png" "$Root/build/windows/"
$Uninstall = Start-Process "$InstallDir/unins000.exe" -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART' -PassThru -Wait
if ($Uninstall.ExitCode -ne 0) { throw "Uninstaller exit $($Uninstall.ExitCode)" }
if (Test-Path "$InstallDir/Strela.exe") { throw 'Uninstall left the executable behind.' }
if (Test-Path 'HKCU:\Software\Classes\Strela.Torrent') { throw 'Uninstall left file registration behind.' }
foreach ($Left in @('HKCU:\Software\Classes\Strela.Magnet', 'HKCU:\Software\Strela\Capabilities')) {
    if (Test-Path $Left) { throw "Uninstall left $Left behind." }
}
if (Get-ItemProperty 'HKCU:\Software\RegisteredApplications' -Name Strela -ErrorAction SilentlyContinue) { throw 'Uninstall left RegisteredApplications entry.' }
if (Get-ItemProperty 'HKCU:\Software\Classes\.torrent\OpenWithProgids' -Name Strela.Torrent -ErrorAction SilentlyContinue) { throw 'Uninstall left OpenWithProgids entry.' }
if ((UserChoices) -ne $DefaultsBefore) { throw 'Uninstaller changed the user default applications.' }
if (-not (Test-Path "$env:STRELA_DATA_DIR/settings.json")) { throw 'Uninstall deleted user settings.' }
Write-Output 'Installation, native UI/engine smoke test and uninstallation passed.'
