<div align="center">
  <img src="assets/images/axiom_logo.png" width="88" height="88" alt="AXIOM Logo" />
  <h1>AXIOM</h1>
  <p><strong>High-Performance Cross-Platform Network Routing &amp; Multi-Protocol Tunneling Client</strong></p>
  <p>Built with custom GLSL optical shaders, a native Win32 &amp; Android VpnService bridge, and an embedded <code>sing-box</code> core.</p>

  <p>
    <a href="https://github.com/lastfeeling/AXIOM/actions/workflows/ci.yml"><img src="https://github.com/lastfeeling/AXIOM/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
    <a href="https://github.com/lastfeeling/AXIOM/releases/latest"><img src="https://img.shields.io/github/v/release/lastfeeling/AXIOM?style=flat-square&color=007AFF&label=release" alt="Latest Release" /></a>
    <img src="https://img.shields.io/badge/platform-Windows%20x64%20%7C%20Android%20ARM64-0F172A?style=flat-square" alt="Platforms" />
    <img src="https://img.shields.io/badge/core-sing--box%20v1.14-10B981?style=flat-square" alt="sing-box Core" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-64748B?style=flat-square" alt="MIT License" /></a>
  </p>
</div>

---

## Overview

**AXIOM** is a desktop and mobile network routing client engineered in Flutter, **Rust** (`axiom_win_native` &amp; `axiom_core` FFI), C++17 (thin Win32 shell), and Kotlin (`VpnService` / Go `libbox`). It combines a memory-safe native systems layer with a GPU-accelerated **Liquid Glass** interface, compiling multi-protocol outbound topologies, split-horizon DNS policies, and binary `.srs` rule-sets into deterministic `sing-box` configurations.

AXIOM defaults to **English** out of the box and supports instant in-app switching between **English** and **Simplified Chinese** (`Settings -> Language`).

---

## Download &amp; Installation

Pre-built signed binaries are published on **[GitHub Releases](https://github.com/lastfeeling/AXIOM/releases/latest)**:

| Platform | Package | Architecture | Notes |
| :--- | :--- | :--- | :--- |
| **Windows 10 / 11** | [`AXIOM-v1.0.25-windows-x64-portable.zip`](https://github.com/lastfeeling/AXIOM/releases/latest) | `x86_64` | Zero-install portable archive; extract and launch `AXIOM.exe` |
| **Windows 10 / 11** | [`AXIOM-v1.0.25-windows-x64-setup.exe`](https://github.com/lastfeeling/AXIOM/releases/latest) | `x86_64` | Standard Inno Setup desktop installer with Start Menu shortcuts |
| **Android 10+** | [`AXIOM-v1.0.25-android-arm64.apk`](https://github.com/lastfeeling/AXIOM/releases/latest) | `arm64-v8a` | Recommended lean build with embedded `libbox.aar` |
| **Android 10+** | [`AXIOM-v1.0.25-android-universal.apk`](https://github.com/lastfeeling/AXIOM/releases/latest) | `arm64` / `arm` / `x86_64` | Universal multi-ABI package |

Verify package integrity against `SHA256SUMS.txt` attached to each release.

---

## Engineering Highlights

### 1. Real-Time GLSL Optical Shader Pipeline
- **Refractive Liquid Glass (`shaders/liquid_glass.frag`)**: Evaluates rounded-box signed distance fields (SDF) in screen space to compute Snell's-law surface normals, dual-pass backdrop refraction, RGB chromatic edge dispersion, and specular Fresnel rim highlights.
- **Dithered Ambient Mesh (`shaders/liquid_mesh.frag`)**: Applies Jorge Jimenez Interleaved Gradient Noise (IGN) with a triangular-PDF sub-LSB distribution (`[-1/255, +1/255]`) to eliminate 8-bit swapchain gradient banding on both Impeller and Skia.
- **Zero-Overhead Solid Fallback**: Supports 3 rendering tiers (`Ultra`, `Standard`, and `Off`), allowing zero-shader solid elevation rendering on low-power devices and Pure Black OLED displays.

### 2. Native Rust Privilege Layer, Binary `.srs` FFI &amp; Zero-Wakeup Telemetry
- **Windows x64 Rust Supervisor &amp; Thin Win32 Bridge (`native/axiom_win_native` + `windows/runner/desktop_bridge.cpp`)**:
  - Implements `AXIOMTunService` (privileged SCM Windows Service + SDDL-hardened overlapped named-pipe IPC), RAII `JobObject` child-process control, UWP AppContainer loopback management, and 32x32 RGBA32 `.exe` process icon extraction in memory-safe Rust.
  - **Sub-2ms Process Crash Watchdog (`--watch-proxy`)**: Pairs registry `RunOnce` power-loss recovery with a 0%-CPU kernel-handle watchdog that rolls back WinINet system proxy settings within milliseconds even if the UI process is forcibly terminated via `taskkill /F`.
  - DWM Mica/Acrylic backdrop integration, DPI-aware system tray state machine, global toggle hotkey (`Ctrl+Alt+A`), and automatic telemetry suspension on screen lock, display sleep, or system suspend (`WM_WTSSESSION_CHANGE` / `WM_POWERBROADCAST`).
- **Cross-Platform Rust Binary `.srs` &amp; Subscription Engine (`native/axiom_core`, `dart:ffi`)**:
  - Decodes `sing-box` LOUDS Succinct Trie (`DomainMatcher` / `AdGuardMatcher`) and 128-bit `IpSet` binary `.srs` rule-sets directly in Rust across Windows (`axiom_core.dll`) and Android (`libaxiom_core.so`), powering 100% bit-exact offline Rule Tester simulation, sub-millisecond in-app **Rule-Set Inspector** (`Settings -> Resources -> Inspect Rules`), and high-throughput Share URI / Base64 / Clash YAML subscription parsing.
- **Android Isolated `:vpn` Process &amp; `libbox` FFI (`MifanVpnService.kt`)**:
  - Runs `MifanVpnService` inside a dedicated `:vpn` OS process (`AxiomVpnIpc.kt`) so dismissing the Flutter UI frees ~190 MB of UI memory without interrupting the active tunnel, seamlessly re-attaching live `ClashApiClient` telemetry when reopened.
  - Implements `sing-box` `PlatformInterface` and `CommandServerHandler` directly over Go `libbox`, including Android 13+ `IpPrefix` route exclusion and cached per-UID package ownership resolution.
  - **Screen-Off Zero-Wakeup Gate**: Listens to `ACTION_SCREEN_OFF` / `ACTION_USER_PRESENT` and disconnects `libbox.CommandClient` status tickers while the display is off, dropping idle background IPC wakeups to zero.
  - **Disconnected Ephemeral Probing**: Spawns an isolated, TUN-free user-space `CommandServer` over loopback HTTP so concurrent `HTTP 204` latency checks work even while the VPN tunnel is disconnected.

### 3. Deterministic Routing, DNS &amp; Multi-Hop DAG Chains
- **Multi-Protocol &amp; Mesh Support**: `VLESS` (XTLS-Vision &amp; REALITY), `VMess`, `Trojan`, `Shadowsocks` (AEAD &amp; 2022 Blake3), `Hysteria2` (Salamander QUIC), `TUIC v5`, `AnyTLS`, `Tsubasa` (Wire-310 post-quantum + FEC/HARQ + multi-path QUIC camouflage), `WireGuard`, `Tailscale` / self-hosted `Headscale` (`tsnet` mesh endpoint + MagicDNS), `SOCKS5`, and `HTTP/HTTPS`.
- **Cycle-Checked Outbound Chains**: `ChainProxyValidator` enforces Directed Acyclic Graph (DAG) invariants across multi-hop `detour` topologies (`Client -> Entry Relay -> Exit Node -> Target`) and injects standalone chains into both Node Mode and Full Clash YAML profiles.
- **Granular Policy Engine**: 32 built-in service routing categories backed by compiled `.srs` binary rule-sets (including dedicated per-service exit binding for AI developer endpoints such as **xAI / Grok**, OpenAI, Anthropic, Gemini, and Cursor), custom domain/CIDR/port/process/package rules, QUIC blocking, and split-horizon DoH / FakeIP DNS.
- **Split-Route-Aware Service Unlock &amp; Traffic Analytics**: Symmetric Bento Exit IP &amp; customizable AI / streaming Service Unlock Quick Check (`ChatGPT`, `Claude`, `Gemini`, `Grok`, `Perplexity`, `Netflix`, `YouTube`, `TikTok`, `Max`, `Spotify`) routed through the live `mixedPort` policy engine, paired with failed connection diagnostics, one-tap quick routing rules, and persistent 30-day traffic rankings across Apps, Domains, and Nodes.
- **Atomic State Persistence**: Configuration snapshots are written via temporary files with automatic `.bak` journaled fallback to prevent state corruption on abrupt shutdowns.

---

## Architecture

```mermaid
flowchart LR
  UI["Flutter UI + GLSL Shaders<br/>(Desktop Inset Rail / Mobile Nav)"] --> Compiler["Config &amp; DAG Compiler<br/>(Node Mode + Clash YAML)"]
  Compiler -->|"Validated JSON + .srs"| Bridge["Native Platform Bridge"]
  Bridge -->|"Windows x64"| Win["Win32 C++ DesktopBridge<br/>(System Proxy / Wintun / Tray)"]
  Bridge -->|"Android"| And["Kotlin MifanVpnService<br/>(VpnService TUN / libbox FFI)"]
  Win --> Core["sing-box Engine"]
  And --> Core
  Core <-->|"Clash REST / WS + Probe Inbound"| Telemetry["Live Connections, URLTest &amp; GeoIP"]
```

### Repository Structure

```text
AXIOM/
├── assets/
│   ├── icons/services/      # Vector brand & category icons (.svg)
│   ├── images/              # Application logo & tray assets
│   └── l10n/                # Runtime localization dictionary (EN default + ZH)
├── lib/
│   ├── app/                 # Adaptive desktop/mobile shell, theme engine, Riverpod state
│   ├── core/
│   │   ├── adapter/         # Cross-platform sing-box lifecycle & process adapter
│   │   ├── clash_api/       # REST/WS telemetry client, smart switcher, GeoIP prober
│   │   ├── compiler/        # sing-box JSON & Clash YAML compilers + DAG validator
│   │   ├── l10n/            # Zero-overhead localization registry
│   │   ├── parser/          # Share URI, Base64, Clash YAML & deep-link parsers
│   │   └── storage/         # Atomic JSON + .bak repository & binary ruleset manager
│   ├── features/            # Modular screens (Dashboard, Profiles, Routing, Monitor, Settings)
│   ├── models/              # Immutable domain models
│   └── ui/                  # Liquid Glass widgets, M3 squircle actuator, desktop chrome
├── native/
│   ├── axiom_core/          # Cross-platform Rust FFI (.srs Succinct Trie, parser, telemetry)
│   └── axiom_win_native/    # Windows Rust SCM TUN service, RAII JobObject & proxy watchdog
├── shaders/                 # Custom GLSL fragment shaders (liquid_glass.frag, liquid_mesh.frag)
├── android/                 # Android Kotlin VpnService, PlatformInterface & libbox integration
├── windows/                 # Windows C++17 runner, Win32 tray/proxy/JobObject bridge & Inno Setup
├── scripts/                 # Asset fetch & release automation scripts
└── test/                    # Parser, compiler schema, and widget test suites
```

---

## Building from Source

### Prerequisites
- **Flutter SDK** `3.38+` (Dart `3.10+`)
- **Rust Toolchain** `stable` (`cargo` / `rustc`, plus `aarch64-linux-android` target for Android NDK builds)
- **Windows Desktop**: Visual Studio 2022 with *Desktop development with C++* workload (Windows 10/11 SDK)
- **Android**: JDK 17, Android SDK &amp; NDK `27+` (plus Go toolchain if building `libbox.aar` from source)

### 1. Fetch Runtime Assets (`sing-box` &amp; `.srs` Rule-Sets)

```powershell
pwsh ./scripts/fetch_assets.ps1 -SingBoxVersion "1.14.13"
```

### 2. Run Static Analysis &amp; Tests

```bash
flutter pub get
flutter analyze --no-fatal-infos
flutter test
```

### 3. Build Release Packages

**Windows x64:**
```powershell
flutter build windows --release
Copy-Item "tools/sing-box/sing-box.exe" "build/windows/x64/runner/Release/sing-box.exe" -Force
```

**Android ARM64:**
```bash
# Place compiled libbox.aar in android/app/libs/libbox.aar (or use .github/workflows/build-android.yml)
flutter build apk --release --target-platform android-arm64
```

---

## Keyboard Shortcuts (Desktop)

| Shortcut | Action |
| :--- | :--- |
| `Ctrl + Alt + A` | Global system-wide hotkey to toggle tunnel connection (customizable) |
| `Ctrl + Shift + A` | In-window shortcut to toggle tunnel connection |

---

## Acknowledgements

- [SagerNet/sing-box](https://github.com/SagerNet/sing-box) — Universal proxy platform and `libbox` mobile library.
- [MetaCubeX/meta-rules-dat](https://github.com/MetaCubeX/meta-rules-dat) — Compiled binary GeoSite and GeoIP `.srs` rule-sets.

## License

Released under the [MIT License](LICENSE). Copyright (c) 2026 [lastfeeling](https://github.com/lastfeeling).
