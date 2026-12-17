Run `pwsh -File windows/tests/install.ps1` after `windows/build.ps1` on a disposable
Windows account (CI does this on its ephemeral runner). It installs/uninstalls the
app and writes that account's file-handler candidate keys and shortcuts. It checks
that existing default app choices are unchanged. All torrent work uses localhost;
DHT, trackers, local discovery and UPnP stay disabled.
Each run uses a new directory so prior downloads cannot satisfy a transfer check.
