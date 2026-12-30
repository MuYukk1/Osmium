<div align="center">
  <img src="./assets/osmium_logo.svg" alt="OsmiumX Logo" width="120" />
  <h1><a href="https://github.com/MuYukk1/OsmiumX">OsmiumX</a></h1>
  <p><b>Unofficial enhanced fork of <a href="https://github.com/OsmiumRemote/Osmium">Osmium</a> with adaptive P2P/MTU streaming, built-in EasyTier virtual LAN, and in-session NIC switching</b></p>
</div>

<p align="center">
  <a href="https://github.com/MuYukk1/OsmiumX/releases"><img src="https://img.shields.io/github/v/release/MuYukk1/OsmiumX?include_prereleases&label=Release&color=blue" alt="Release" /></a>
  <img src="https://img.shields.io/badge/Platform-Windows%2010%2F11%20%7C%20Android-brightgreen" alt="Platform" />
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-Apache_2.0-orange" alt="License" /></a>
  <a href="./assets/licenses/EasyTier-LGPL-3.0.txt"><img src="https://img.shields.io/badge/Bundled%20EasyTier-LGPL_3.0-purple" alt="EasyTier License" /></a>
  <a href="https://github.com/MuYukk1/OsmiumX/stargazers"><img src="https://img.shields.io/github/stars/MuYukk1/OsmiumX?style=flat&color=yellow" alt="Stars" /></a>
</p>

- [简体中文](./README-CN.md) · [Downloads (Releases)](https://github.com/MuYukk1/OsmiumX/releases)
- Upstream Projects: [OsmiumRemote/Osmium](https://github.com/OsmiumRemote/Osmium) (Apache-2.0) · [EasyTier/EasyTier](https://github.com/EasyTier/EasyTier) (LGPL-3.0)

> [!NOTE]
> **OsmiumX is an unofficial community derivative of [OsmiumRemote/Osmium](https://github.com/OsmiumRemote/Osmium)** and is not affiliated with the upstream Osmium team. It preserves full upstream protocol compatibility and core features (4K/240FPS/HDR zero-copy streaming, bidirectional audio, privacy screen, file transfer, remote shell) while adding transport reliability, built-in virtual LAN, and usability improvements.

---

## Key Improvements Over Upstream Osmium

### 1. Adaptive Transport & Streaming Stability (Zero-Config Auto)
- **PLPMTUD Auto-MTU Probing & Blackhole Self-Healing**: Automatically discovers true path MTU (for PPPoE, VPN, tunnel, and constrained ISP links) with FEC-safe zero-frame blackhole recovery.
- **RTT Candidate Racing & NIC Routing Policy**: Supports `Auto / PreferSelected / OnlySelected` network adapter routing both in Settings and live inside the remote session bar (**More → Switch Network Adapter**), racing direct candidates for lowest latency.
- **Virtual LAN Transport Decoupling**: Accurately detects `OsmiumLAN`, external EasyTier (`et_*` / `IF_TYPE_PROP_VIRTUAL`), Tailscale, ZeroTier, and WireGuard adapters — enabling account-free LAN pairing while applying WAN-safe pacing, FEC, and bitrate control (`P2pIPv4`) instead of physical-LAN bursts.
- **Congestion-Bounded Pacer & Encoder Circuit Breaker**: Adds send-pressure overrun detection, non-runtime encoder reopen throttling, cross-process crash guard, and client catch-up frame skipping.
- **Sparse Per-Device Profile Overrides**: Remembers per-host resolution/FPS/bitrate overrides while inheriting unmodified defaults from global settings.

### 2. Unified Physical/Virtual LAN & Built-In EasyTier Room
- **Unified LAN Discovery UI**: Displays active physical and virtual NIC badges at a glance and scans across all eligible physical and virtual adapters (automatically preferring physical LAN when a host is reachable on both).
- **Built-In EasyTier P2P Mesh Room**: Share a single room code for LAN game sessions and account-free low-latency remote control, with zero background processes when idle.
- **User-Controlled Nodes & Latency Probe**: Toggle between P2P-only hole punching and relay fallback, configure custom public or self-hosted bootstrap nodes (no hardcoded dead public servers), and probe node reachability/RTT while letting EasyTier's built-in `latency_first` select the best route automatically.

### 3. UI Responsiveness & Everyday Tray Experience
- **Default Close-to-Tray (Upstream Single-Process WinUI Trimming)**: Closing the main window hides to tray by default, leveraging upstream's patched WinUI 2.7 and hidden-window Composition release (0% GPU) while keeping instant window restore, live control during active host sessions, and full approval dialogs.
- **Non-Blocking Async Settings Page**: Moves display, GPU, driver, DriverStore, service, and NIC enumeration off the UI thread with per-tab lazy loading.

---

## Downloads & Usage

Grab prebuilt packages from **[GitHub Releases](https://github.com/MuYukk1/OsmiumX/releases)**:

| Platform | Package | Notes |
| --- | --- | --- |
| Windows x64 (Installer) | `OsmiumX-Setup-win-x64-v*.exe` | Supports in-place upgrade; user data stored in `%LocalAppData%\Osmium` |
| Windows x64 (Portable) | `OsmiumX-Portable-win-x64-v*.zip` | Extract and run; place an empty `portable.dat` next to `Osmium.exe` to isolate data in `OsmiumData\` |
| Windows ARM64 | `OsmiumX-Setup-win-arm64-v*.exe` / `Portable` | For Windows ARM64 devices |
| Android | `OsmiumX-Android-arm64-v8a-v*.apk` (phones)<br>`OsmiumX-Android-x86_64-v*.apk` (emulators/x86) | Built via GitHub Actions |

> [!IMPORTANT]
> - OsmiumX uses **independent Semantic Versioning** (e.g., `v0.1.0`), with the synced upstream Osmium version noted in each Release.
> - In-app update checks query `MuYukk1/OsmiumX` GitHub Releases so upstream official updates will not overwrite OsmiumX.
> - Optional cloud account/relay features remain compatible with upstream signaling servers (or a custom signaling URL in Settings); LAN direct and built-in virtual LAN modes work completely without an account.
> - Independent OsmiumX builds are **not signed with upstream's SignPath certificate**; verify downloads against `SHA256SUMS.txt` in each Release.

---

## Branch Strategy

| Branch | Purpose |
| --- | --- |
| `master` | Clean mirror of `OsmiumRemote/Osmium` for upstream syncing |
| `osmiumx` | Stable OsmiumX branch for official GitHub Releases |
| `osmiumx-test` | Active development and testing branch |

---

## Open-Source Licenses & Attribution

| Component | License | Source & Compliance Notes |
| --- | --- | --- |
| **Osmium (Upstream Base)** | [Apache License 2.0](./LICENSE) | [OsmiumRemote/Osmium](https://github.com/OsmiumRemote/Osmium); original copyright & MIT transition notices preserved verbatim in [NOTICE](./NOTICE) |
| **OsmiumX Modifications** | [Apache License 2.0](./LICENSE) | [MuYukk1/OsmiumX](https://github.com/MuYukk1/OsmiumX), licensed under Apache-2.0 |
| **EasyTier (Bundled Virtual LAN)** | [LGPL-3.0](./assets/licenses/EasyTier-LGPL-3.0.txt) | [EasyTier/EasyTier](https://github.com/EasyTier/EasyTier) (`v2.7.2` source: [Tag v2.7.2](https://github.com/EasyTier/EasyTier/releases/tag/v2.7.2)). Bundled as unmodified standalone executables in `easytier/` and invoked out-of-process; users may independently inspect or replace them |
| **Other Third-Party Libraries** | See `licenses/` in builds | FFmpeg, SDL3, Opus, FluentSystemIcons, xterm.js, Wintun, etc. retain their respective licenses |

See [LICENSE](./LICENSE) and [NOTICE](./NOTICE) for full legal texts.
