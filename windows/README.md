# Strela for Windows

A WPF desktop shell using the same Rust engine as the macOS app. The controls
use the Windows Fluent theme and follow the system light/dark setting. No webview
or browser process is used.

## Install

Download `Strela-0.2.0-windows-x64-setup.exe` from the
[releases page](https://github.com/vlados/strela/releases). Run it, choose a folder
and finish the installation. Windows 10 22H2 or Windows 11, x64, is required.
The .NET runtime is included; the computer needs no development tools or extra
runtime download. Installation is per user and does not request administrator
access.

The installer adds a Start menu shortcut, an optional desktop shortcut, and an
entry in Installed apps for removal. Its optional file-registration task makes
Strela available in **Open with** and **Default apps** for `.torrent` files and
`magnet:` links. It preserves any existing default application. Choose Strela
from Windows Settings (there is a button in Strela's settings).

The preview installer is not code-signed. Windows may show an unknown-publisher
or SmartScreen message. Check the release's SHA-256 if Windows flags the file.

## What is included

- Opening multiple `.torrent` files, drag and drop, magnet links and info hashes
- A single application instance: files from Explorer or a browser are forwarded
  to the existing window
- Filters, search, progress, time remaining, download/upload speeds
- Extended selection with Ctrl/Shift, pause/resume and removal with an explicit
  choice about deleting downloaded files
- File selection and connected peers in the details panel
- Creating a torrent from a file or directory
- A download folder, rate limits and DHT, UPnP, LSD and uTP settings
- Session persistence and fast resume

The interface is in Bulgarian, matching the first macOS version. This Windows
build does not send crash reports or other telemetry. Closing its main window
stops the engine and exits; it does not keep a hidden background instance alive.

Data lives in `%LOCALAPPDATA%\Strela`, downloads in the current user's Downloads
folder (or the folder selected in settings). Uninstalling removes the program
and its registrations, and keeps downloads and settings. Network settings take
effect after a restart; speed limits apply immediately.

## Build

On Windows install Rust's MSVC toolchain, Visual Studio Build Tools with **Desktop
development with C++**, the .NET 10 SDK, PowerShell 7 and Inno Setup 6.

```powershell
pwsh -File windows/build.ps1
```

This produces a self-contained app under `build/windows/app` and the installer
under `build/windows`. `-SkipInstaller` builds just the app. No change to the Mac
build or its SwiftUI sources is needed.

## Verification

The Windows workflow builds the Rust DLL and WPF application, makes the installer,
installs it into a path containing spaces, and starts the installed executable.
The app's `--smoke-test` entry point requires `STRELA_OFFLINE=1` and explicit
`STRELA_DATA_DIR` / `STRELA_DOWNLOAD_DIR` overrides; it exercises the
C bridge, Unicode file paths, torrent creation, pause/resume, limits, file
selection, removal, persistence of settings and rendering a WPF window. A local
seeder provides a complete transfer, checked with SHA-256. A second process tests
repeated magnet and relative-path forwarding, including a large batch of Unicode
paths, to the first instance. The workflow then uninstalls
and verifies that registrations are removed and user settings are preserved.

The resulting window image and installer are attached to the workflow run.
A public-swarm transfer on an end-user Windows computer, Windows 10, ARM64
emulation, router port forwarding and assistive technologies still need manual
verification.
