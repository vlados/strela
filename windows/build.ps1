param([switch]$SkipInstaller)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Root = Split-Path $PSScriptRoot -Parent
Push-Location $Root
try {
    if (-not $IsWindows) { throw 'Build on Windows with PowerShell 7.' }
    $Version = ([xml](Get-Content windows/Strela/Strela.csproj)).Project.PropertyGroup.Version
    $Out = Join-Path $Root 'build/windows'
    $Publish = Join-Path $Out 'app'
    New-Item -ItemType Directory -Force $Out | Out-Null
    $SavedFlags = $env:RUSTFLAGS
    try {
        $env:RUSTFLAGS = "$SavedFlags -C target-feature=+crt-static".Trim()
        cargo build --locked --release --target x86_64-pc-windows-msvc -p strela-core -p strela-cli
        if ($LASTEXITCODE) { throw 'Rust build failed.' }
    } finally { $env:RUSTFLAGS = $SavedFlags }
    dotnet publish windows/Strela/Strela.csproj -c Release -r win-x64 --self-contained true `
        -p:PublishSingleFile=false -o $Publish
    if ($LASTEXITCODE) { throw 'Windows UI build failed.' }
    Copy-Item target/x86_64-pc-windows-msvc/release/strela_core.dll $Publish
    Copy-Item LICENSE,THIRD_PARTY_LICENSES.md $Publish
    $Notices = Join-Path $Publish 'licenses'
    New-Item -ItemType Directory -Force $Notices | Out-Null
    $Packages = if ($env:NUGET_PACKAGES) { $env:NUGET_PACKAGES } else { Join-Path $env:USERPROFILE '.nuget/packages' }
    $RuntimeInfo = Get-Content (Join-Path $Publish 'Strela.runtimeconfig.json') -Raw | ConvertFrom-Json
    foreach ($Framework in $RuntimeInfo.runtimeOptions.includedFrameworks) {
        $PackageName = "$($Framework.name.ToLowerInvariant()).runtime.win-x64"
        $PackageDir = Join-Path $Packages "$PackageName/$($Framework.version)"
        $RequiredNotices = if ($Framework.name -eq 'Microsoft.WindowsDesktop.App') {
            @('LICENSE')
        } else {
            @('LICENSE.TXT', 'THIRD-PARTY-NOTICES.TXT')
        }
        foreach ($Notice in $RequiredNotices) {
            $File = Join-Path $PackageDir $Notice
            if (-not (Test-Path $File)) { throw "Missing runtime notice: $File" }
            Copy-Item $File (Join-Path $Notices "$PackageName-$Notice")
        }
    }
    if (-not $SkipInstaller) {
        $Iscc = Get-Command ISCC.exe -ErrorAction SilentlyContinue
        if ($Iscc) { $Compiler = $Iscc.Source }
        else { $Compiler = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe" }
        if (-not (Test-Path $Compiler)) { throw 'Install Inno Setup 6 (https://jrsoftware.org/isdl.php) to build the installer.' }
        & $Compiler "/DAppVersion=$Version" "/DPublishDir=$Publish" "/DOutputDir=$Out" windows/installer/Strela.iss
        if ($LASTEXITCODE) { throw 'Installer build failed.' }
        Get-FileHash (Join-Path $Out "Strela-$Version-windows-x64-setup.exe") -Algorithm SHA256
    }
} finally { Pop-Location }
