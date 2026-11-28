# Mifan — Cross-Platform Proxy Client

A modern multi-platform proxy client inspired by **NekoBox** and **v2rayN**, built with **Flutter + abstract multi-core architecture** (`sing-box` first, designed for desktop `Xray-core` & `Mihomo` extensions).

## Features (Phase 1 — Core + Android)
- **Dual-Mode Engine**:
  - **Node List Mode (Default)**: Editable node cards grouped by subscription, `Subscription-Userinfo` traffic & expiry progress bar, TCP Ping & HTTP 204 URLTest, latency sorting, and **Chain Proxy (Relay -> Landing)** with DAG cycle prevention.
  - **Full Profile Mode**: Import and run complete **Clash / Mihomo YAML** (preserving `proxy-groups` & `rules`) or native **sing-box JSON** profiles.
- **Full Protocol Support**: `VLESS` (REALITY / XTLS-Vision / WS / gRPC / HTTPUpgrade), `VMess`, `Trojan`, `Shadowsocks` (incl. 2022), `Hysteria2`, `TUIC v5`, `SOCKS5`, `HTTP(S)`.
- **Smart Import & Export**: Clipboard one-tap import, camera & gallery QR scanner, Base64 / Clash YAML / sing-box JSON auto-detection, share URI & QR code export.
- **Routing & Anti-Leak DNS**: Bypass LAN/CN, GFW-only, Global, Direct presets; visual custom routing rules (domain, IP CIDR, Android package name, desktop process name); built-in AdBlock (`.srs`); switchable **Real-IP Split DNS** & **FakeIP** mode.
- **Android Native Integration**: `MifanVpnService` foreground service, live traffic speed notification, `libbox.aar` PlatformInterface bridge, and **Per-App Proxy** (whitelist/blacklist with search & system app filter).
- **Live Observability**: Real-time upload/download speed, active connections inspector (with single-connection kill & kill-all), live filtered core logs, and compiled `sing-box` JSON inspector.

## Quick Setup
```powershell
# Fetch sing-box v1.14.6 desktop binary & official .srs rule-sets
./scripts/fetch_assets.ps1

# Install dependencies, run static analysis & tests (incl. sing-box check schema validation)
flutter pub get
flutter analyze
flutter test
```
