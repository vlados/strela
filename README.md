<p align="center">
  <img src="app/Assets/AppIcon-1024.png" width="128" alt="Strela icon">
</p>

<h1 align="center">Strela</h1>

<p align="center">
  A native BitTorrent client for macOS and Windows.<br>
  Native desktop interfaces, one Rust engine.
</p>

<p align="center">
  <a href="https://github.com/vlados/strela/releases"><img src="https://img.shields.io/github/v/release/vlados/strela?include_prereleases&label=download" alt="Download"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-blue" alt="macOS 15 or later">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-lightgrey" alt="Apple Silicon">
  <a href="https://github.com/vlados/strela/actions/workflows/build.yml"><img src="https://github.com/vlados/strela/actions/workflows/build.yml/badge.svg" alt="Build status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license"></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-dark.png">
    <img src="docs/screenshot-light.png" width="900" alt="Strela's main window: a sidebar with filters, the torrent list and a details panel">
  </picture>
</p>

Strela (стрела) is Bulgarian for *arrow*. It is a torrent client that looks and
behaves like a Mac app because it is one: the window, the sidebar, the toolbar,
the menus and the settings are plain SwiftUI, and the BitTorrent work is done by
a Rust library linked straight into the app. There is no web view, no bundled
browser and no background helper. The Windows version uses WPF with the Fluent
theme and loads the same Rust engine through its three-function C interface.

> **Early preview.** Strela downloads real torrents today, but it is version 0.1
> and parts of it have not been tested yet. See [Status](#status) before you rely
> on it. The interface is currently in **Bulgarian only**; English is the next
> thing on the list.

## What it does

- Opens `.torrent` files and `magnet:` links from Finder, the browser, the
  clipboard, or by dropping them on the window
- Can register itself as the default app for both, from the first-launch prompt
  or from Settings
- A list built around the two things you look for first: how far along each
  torrent is and how long it still needs
- Sidebar filters (all, downloading, seeding, finished, paused, errors) and search
- A details panel per torrent: progress, speeds, files with per-file selection,
  and the connected peers
- Pause, resume, remove (with or without the files), reveal in Finder, copy the
  magnet link
- Global download and upload speed limits from the toolbar
- Creates a `.torrent` from a file or a folder
- DHT, local peer discovery and UPnP port mapping, each with its own switch
- Follows the system light and dark appearance

## Install

### Windows

Download **Strela-0.2.0-windows-x64-setup.exe** from the
[releases page](https://github.com/vlados/strela/releases) and run it. The installer
includes the runtime, Start menu integration and uninstallation. It supports
Windows 10 22H2 / Windows 11 (x64). This is an unsigned preview.

See the [Windows guide](windows/README.md) for installation, file associations,
build instructions and the test coverage.

### macOS

1. Download `Strela-0.1.1-arm64.zip` from the
   [releases page](https://github.com/vlados/strela/releases).
2. Unzip it and move `Strela.app` to `/Applications`.
3. Open it. The build is not notarized by Apple, so macOS will refuse the first
   time. Go to **System Settings → Privacy & Security**, scroll down and choose
   **Open Anyway**. You only need to do this once.

If you prefer the terminal, this removes the quarantine flag instead of step 3:

```bash
xattr -dr com.apple.quarantine /Applications/Strela.app
```

macOS requirements: a Mac with Apple Silicon and macOS 15 or later.

## Build from source

For Windows, see [windows/build.ps1](windows/build.ps1). The instructions below
are for macOS.

You need the Xcode command line tools and a Rust toolchain. The crates use the
2024 edition, so Rust older than 1.85 will not do; the release was built with
Rust 1.99 and Swift 6.4.

```bash
git clone https://github.com/vlados/strela.git
cd strela
./build.sh
open build/Strela.app
```

The engine has its own tests, `cargo test -p strela-core`, and so do the parts of
the app that work without a window, `app/Tests/run.sh`.

`build.sh` compiles the Rust core into a static library, compiles the Swift
sources against it with `swiftc`, assembles `Strela.app` by hand and signs it
ad hoc. There is no Xcode project to keep in sync.

## How it is put together

```
app/            SwiftUI shell (about 2,300 lines of Swift)
  Sources/        views, the observable store, settings
  Bridge/         C header for the three functions the core exports
  Tests/          checks for the parts that need no window
crates/core/    the engine (about 600 lines of Rust): JSON commands over librqbit, plus the C FFI
crates/cli/     the same engine driven from stdin, for scripts and tests
windows/        WPF shell, self-contained Windows build and Inno Setup installer
build.sh        builds everything into build/Strela.app
```

The boundary between Swift and Rust is deliberately narrow. The core exports
three C functions: start the engine, run one command, free a string. Every
command is a JSON object in and a JSON envelope out:

```json
{"cmd": "add", "source": "magnet:?xt=urn:btih:…", "paused": false}
```

That keeps the Swift side free of unsafe pointer juggling, and it means anything
the app can do, the command line driver can do too. This one starts an engine
that stays off the network and asks it what it has:

```bash
cargo build -p strela-cli
echo '{"cmd":"snapshot"}' | target/debug/strela-cli \
  '{"download_dir":"/tmp/strela/dl","data_dir":"/tmp/strela/data","enable_dht":false,"enable_trackers":false,"enable_upnp":false,"enable_lsd":false}'
```

The BitTorrent protocol itself (peers, pieces, DHT, trackers) comes from
[librqbit](https://github.com/ikatson/rqbit).

### Running a test instance

Three environment variables keep a development copy away from your real library
and, if you want, off the network:

| Variable | Effect |
| --- | --- |
| `STRELA_DATA_DIR` | where the session state is kept |
| `STRELA_DOWNLOAD_DIR` | default download folder |
| `STRELA_OFFLINE=1` | no DHT, trackers, UPnP or local discovery |
| `STRELA_INITIAL_PEERS` | comma-separated `ip:port` list to dial for every torrent |

With `strela-cli` seeding on localhost and `STRELA_INITIAL_PEERS` pointing at it
you get a complete swarm on one machine.

### Crash reports (macOS)

The Windows preview has no crash reporting service.

A build you make yourself contains no reporting service. The released builds include
[Sentry](https://sentry.io), and it stays off until you agree: Strela asks once, and
the answer can be changed in Settings.

If you agree, a crash is sent at the next launch. The report holds the versions, the
Mac model, memory and language, the code that was running, and a random number for
the installation. Torrents, trackers, files and the name of your home folder are left
out, and so is everything that is not a crash: no usage statistics, no launches, no
network activity. Your IP address and location are not stored with it.

Without Sentry, Strela reads the report macOS keeps in
`~/Library/Logs/DiagnosticReports` and offers to open a filled-in GitHub issue in
your browser; you read it and you submit it. The title ends with a fingerprint of the
crash, and a workflow uses it to collect repeats under the first report.

To build with your own Sentry project, put `STRELA_SENTRY_DSN=…` in
`~/.config/strela/sentry.env`. `build.sh` then downloads the SDK, and leaves
`build/Strela.dSYM` to upload with `sentry debug-files upload`.

## Status

What has been exercised so far:

- downloading from a public swarm (a Debian installer image) with every finished
  piece checked against the hashes in the torrent
- complete downloads inside a local swarm of up to 30 seeders, with the result
  byte-identical to the source
- pause and resume, the speed limit, DHT bootstrap, the peers and files panels
- opening several `.torrent` files at once (there is a regression test for the
  engine side of this)
- becoming the default app for `.torrent` files and magnet links
- eleven torrents with 30 peers each, started with the 256 open files that macOS
  gives an app (0.1.0 crashed there)

What has **not** been tested yet, so treat it as unknown:

- magnet links resolved over the public network
- uploading to peers on the internet and accepting incoming connections
- UPnP port mapping on a real router
- the upload limit, and choosing a limit from the toolbar menu (the download
  limit was set through preferences)
- unticking files in the details panel, and the "create torrent" window (the
  engine command behind it is used by the tests)
- right-click, double-click, Shift-click, Command-click and the arrow keys in the
  list in a real window (the selection rules themselves were checked separately)
- a crash report all the way to a submitted issue, and the grouping workflow on
  real issues
- VoiceOver
- Intel Macs (the build script should handle them, nobody has tried)

Known rough edges: memory use has not been tuned (a footprint of about 270 MB
with an empty list), a freshly added torrent briefly shows "checking" before it
starts, torrents restored after a restart only find peers again through DHT or
trackers, and there is no English interface yet.

## Contributing

Issues and pull requests are welcome. The most useful things right now are an
English localisation, reports from routers where UPnP does or does not work, and
anything in the "not tested" list above. Please keep changes small and say how
you checked them.

## A note on use

Strela is a tool for moving files over BitTorrent. Use it for content you have
the right to download and share.

## License

[MIT](LICENSE). Strela links a number of Rust crates under their own permissive
licenses; they are listed in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
