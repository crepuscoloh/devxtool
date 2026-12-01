# devxtool

Cross-platform Xcode replacement with a clean, built-in graphical interface. Build, inspect, and deploy iOS apps with SwiftPM on Linux, Windows (WSL), and macOS.

> [!NOTE]
> **Fork Notice:** **`devxtool`** (`crepuscoloh/devxtool`) is an enhanced fork of the original [**`xtool`**](https://github.com/xtool-org/xtool) project created by Kabir Oberai and the `xtool-org` contributors.
>
> `devxtool` maintains full compatibility with `xtool` CLI commands and `xtool.yml` project configurations (and builds both `devxtool` and `xtool` binaries), while adding a clean cross-platform graphical interface (**devxtool Studio**) and expanded developer utilities.

## What's New in devxtool

Compared to upstream `xtool`, `devxtool` adds:

- **Cross-Platform Graphical Interface (`devxtool ui` / `devxtool gui`)** — Built-in local desktop web studio with zero external runtime dependencies (works identically on Linux, Windows/WSL, and macOS), Light & Dark themes, live streaming task console, folder browser, visual `xtool.yml` editor, device & installed apps manager, Apple Developer Services viewer, and interactive Doctor diagnostics.
- **Upgraded macOS Native App** — Clean SwiftUI interface with Studio launcher, live Doctor environment checks, and one-click CLI setup for both `devxtool` and `xtool`.
- **Environment Diagnostics (`devxtool doctor`)** — Single-command health check covering Swift toolchain, Darwin Swift SDK, Apple Developer authentication, USBMux/connected devices, workspace `xtool.yml`, and cache usage (with `--json`).
- **Installed App Manager (`devxtool apps`)** — List and filter user or system apps on connected iOS devices (with `--json`), plus one-click Launch and Uninstall in the GUI.
- **Device Inspector (`devxtool info` & `devices --json`)** — Inspect connected device hardware model, OS/build version, CPU architecture, Wi-Fi address, and battery status.
- **Project & Bundle Inspector (`devxtool inspect`)** — Inspect SwiftPM projects, `xtool.yml`, `.app` bundles, and `.ipa` archives (Info.plist metadata, frameworks, extensions, embedded provisioning profile).
- **Artifact & Cache Cleaner (`devxtool clean`)** — Safely clean `xtool/`, `.build/`, and global cache directories with `--dry-run`, `--cache`, and `--all`.
- **Project Starter Templates (`devxtool new --template`)** — Scaffold `basic`, `tabs`, or `navigation` SwiftUI starter apps with custom `--bundle-id`, `--org-id`, and `--directory`.

## Core Capabilities (inherited from xtool)

- Build SwiftPM packages into iOS `.app` and `.ipa` bundles on Linux, WSL, and macOS
- Automatically sign, provision, and install iOS apps onto physical devices
- Interact with Apple Developer Services programmatically (`teams`, `certificates`, `identifiers`, `devices`, `profiles`)
- Generate Xcode projects and provide SourceKit-LSP / Build Server Protocol (BSP) IDE support

## Graphical Interface (`devxtool Studio`)

Launch the clean, minimalist graphical interface from any directory:

```bash
devxtool ui
# or using the alias / compatible xtool binary:
devxtool gui
xtool ui
```

Options:

- `--port <port>` — Local port to listen on (default: `8420`, or `0` for an automatic free port)
- `--project <path>` — Initial workspace directory to open
- `--no-open` — Start the server without automatically opening your default browser

`devxtool Studio` binds strictly to `127.0.0.1` and protects all mutating actions with a per-session cryptographic token.

![devxtool Studio Graphical Interface](Documentation/devxtool-studio.png)

## Getting Started

### Install Prebuilt Release (Windows WSL / Linux — Recommended)

Download and install the standalone no-FUSE **WSL / Linux** release (includes both `devxtool` and `xtool` commands plus the bundled **devxtool Studio** GUI assets):

```bash
curl -fsSL https://github.com/crepuscoloh/devxtool/releases/latest/download/install-wsl.sh | bash
```

Or download directly from [GitHub Releases](https://github.com/crepuscoloh/devxtool/releases/latest):
- **`devxtool-wsl-x86_64.tar.gz`** — Portable WSL / Linux bundle (requires no FUSE; extract and run `./install.sh`)
- **`devxtool-x86_64.AppImage`** — Single-file Linux AppImage

> **WSL tip:** Running `devxtool ui` inside WSL automatically opens **devxtool Studio** in your Windows default browser. For physical iOS devices over USB on WSL, see [Microsoft's USBIPD guide](https://learn.microsoft.com/en-us/windows/wsl/connect-usb) and make sure `usbmuxd` is installed (`sudo apt-get install usbmuxd`).

### Build from Source (Linux / macOS)

Requires Swift 6.2+ (Swift 6.4+ recommended for Swift Build support) and `libimobiledevice` / `usbmuxd` on Linux.

```bash
git clone https://github.com/crepuscoloh/devxtool.git
cd devxtool

# Build both devxtool and xtool binaries
swift build --product devxtool
swift build --product xtool

# Or launch the graphical interface directly
swift run devxtool ui
```

On macOS, to build the native SwiftUI `.app` bundle (with Keychain entitlements):

```bash
make mac
```

On Linux, you can also develop or build inside Docker using the included `Dockerfile` and `docker-compose.yml`:

```bash
docker compose run --build --rm xtool
```

### Quick Workflow

```bash
# 1. Check your environment
devxtool doctor

# 2. Authenticate with Apple & configure the Darwin SDK (Linux/WSL)
devxtool setup

# 3. Create a new iOS project from a starter template
devxtool new MyApp --template tabs --org-id dev.myorg
cd MyApp

# 4. Open the graphical interface or build & run from CLI
devxtool ui
# or:
devxtool dev
```

## Command Line Interface

Both `devxtool` and `xtool` expose the exact same CLI interface:

```text
OVERVIEW: Cross-platform Xcode replacement with built-in GUI (enhanced fork of
xtool)

USAGE: devxtool <subcommand>

OPTIONS:
  --version               Show the version.
  -h, --help              Show help information.

INTERFACE SUBCOMMANDS:
  ui, gui                 Launch the devxtool graphical interface in your
                          browser

CONFIGURATION SUBCOMMANDS:
  setup                   Set up xtool for iOS development
  auth                    Manage Apple Developer Services authentication
  sdk                     Manage the Darwin Swift SDK
  doctor                  Diagnose environment, SDK, auth, devices, and project
                          health

DEVELOPMENT SUBCOMMANDS:
  new                     Create a new devxtool SwiftPM project
  dev                     Build and run an xtool SwiftPM project
  inspect                 Inspect a project directory, .app bundle, or .ipa
                          archive
  clean                   Clean project build outputs and devxtool cache
                          artifacts
  ds                      Interact with Apple Developer Services

DEVICE SUBCOMMANDS:
  devices                 List devices
  info                    Show detailed information about a connected iOS device
  apps                    List installed apps on a connected iOS device
  install                 Install an ipa file to your device
  uninstall               Uninstall an installed app
  launch                  Launch an installed app

  See 'devxtool help <subcommand>' for detailed help.
```

## Library Usage

You can consume `devxtool` as a Swift Package by adding `XKit` or `XToolSupport` as a SwiftPM dependency:

```swift
// package dependency:
.package(url: "https://github.com/crepuscoloh/devxtool", branch: "main")
// target dependency:
.product(name: "XKit", package: "devxtool")
```

> Note: While CLI compatibility is preserved, the Swift library API is not semver-stable.

## Attribution & License

`devxtool` is forked from [**xtool**](https://github.com/xtool-org/xtool) by Kabir Oberai and the `xtool-org` community. All original credits and licensing terms are preserved in [LICENSE.md](LICENSE.md).
