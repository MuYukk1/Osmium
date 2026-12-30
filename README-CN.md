<div align="center">
  <img src="./assets/osmium_logo.svg" alt="OsmiumX Logo" width="120" />
  <h1><a href="https://github.com/MuYukk1/OsmiumX">OsmiumX</a></h1>
  <p><b>基于 <a href="https://github.com/OsmiumRemote/Osmium">Osmium</a> 的非官方增强衍生版：自适应抗抖动串流、内置 EasyTier 虚拟局域网联机、会话内网卡切换</b></p>
</div>

<p align="center">
  <a href="https://github.com/MuYukk1/OsmiumX/releases"><img src="https://img.shields.io/github/v/release/MuYukk1/OsmiumX?include_prereleases&label=Release&color=blue" alt="Release" /></a>
  <img src="https://img.shields.io/badge/Platform-Windows%2010%2F11%20%7C%20Android-brightgreen" alt="Platform" />
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-Apache_2.0-orange" alt="License" /></a>
  <a href="./assets/licenses/EasyTier-LGPL-3.0.txt"><img src="https://img.shields.io/badge/Bundled%20EasyTier-LGPL_3.0-purple" alt="EasyTier License" /></a>
  <a href="https://github.com/MuYukk1/OsmiumX/stargazers"><img src="https://img.shields.io/github/stars/MuYukk1/OsmiumX?style=flat&color=yellow" alt="Stars" /></a>
</p>

- [English](./README.md) · [下载发行版（Releases）](https://github.com/MuYukk1/OsmiumX/releases)
- 上游项目：[OsmiumRemote/Osmium](https://github.com/OsmiumRemote/Osmium)（Apache-2.0） · [EasyTier/EasyTier](https://github.com/EasyTier/EasyTier)（LGPL-3.0）

> [!NOTE]
> **OsmiumX 是基于 [OsmiumRemote/Osmium](https://github.com/OsmiumRemote/Osmium) 的非官方社区衍生项目**，与上游官方团队无隶属关系。OsmiumX 完整保留上游 4K/240FPS/HDR 硬件零拷贝串流、双向音频、隐私屏、文件传输、远程 Shell 等全部能力，并保持协议完全兼容，同时针对跨网稳定性、虚拟局域网联机与日常使用体验做了持续增强。

---

## OsmiumX 相比上游的主要改进

### 1. 串流稳定性与自适应传输（全自动零配置）
- **PLPMTUD 自动 MTU 探测与黑洞自愈**：会话建立后自动探测真实路径 MTU（覆盖 PPPoE / VPN / 隧道 / 运营商小 MTU 链路），结合 FEC 安全判定在发生 MTU 黑洞时自动降包恢复，无需手动反复试探包长。
- **多候选 RTT 竞速与网卡选路策略**：支持在「设置 → 网络」及**远控悬浮控制栏「更多 → 切换网卡」**中随时切换物理/虚拟网卡（自动 / 优先指定网卡 / 严格锁定），并在直连握手阶段并发竞速，优先选出真实最低延迟路径。
- **虚拟局域网媒体策略解耦**：精确识别 `OsmiumLAN`、`et_*`（`IF_TYPE_PROP_VIRTUAL`）、Tailscale、ZeroTier、WireGuard 等虚拟组网网卡，走局域网免账号配对的同时自动套用跨网安全传输策略（Pacing + FEC + 自适应码率），避免虚拟局域网误用物理内网超高码率导致卡顿掉帧。
- **拥塞受控 Pacer 与编码器熔断保护**：增加发送压力检测与拥塞上限、非运行期编码器重启节流与跨进程崩溃熔断机制，以及客户端追帧跳渲染（降低积压延迟）。
- **每设备稀疏配置覆盖**：不同被控设备可独立记忆分辨率、帧率、码率等覆写项，未修改项继续继承全局默认设置。

### 2. 融合式局域网直连 & 内置 EasyTier 虚拟局域网
- **物理 / 虚拟局域网统一界面**：局域网页面顶部实时展示当前可用物理与虚拟网卡标签，支持跨多网卡自动广播发现与设备去重（同一设备同时可达时优先物理内网）。
- **内置 EasyTier P2P 组网房间**：输入同一房间码即可创建/加入虚拟局域网，支持游戏联机与免账号低延迟远控；未入房时零后台进程、零额外内存占用。
- **透明可控的节点策略**：支持一键切换「仅 P2P 打洞（不走中继）」或「允许节点中继兜底」、自定义公共/自建节点与连通性测速（EasyTier 内置 `latency_first` 多节点并发择优，不内置失效公共节点）。

### 3. 界面流畅度与日常托盘体验优化
- **默认关闭到托盘（遵循上游单进程裁剪方案）**：关闭主窗口默认隐藏至系统托盘，依托上游 WinUI 2.7 内存裁剪与隐藏窗口释放 Composition 资源（0% GPU），兼顾秒开主界面、被控时随时查看/断开以及完整审批弹窗体验。
- **设置页异步懒加载**：将显示器、GPU、驱动、DriverStore、系统服务与网卡探测全部移至后台异步并按 Tab 懒加载，解决进入设置页时的界面卡顿。

---

## 下载与使用

前往 **[Releases](https://github.com/MuYukk1/OsmiumX/releases)** 下载对应平台的安装包：

| 平台 | 发行包 | 说明 |
| --- | --- | --- |
| Windows x64（正式安装） | `OsmiumX-Setup-win-x64-v*.exe` | 标准安装程序，支持原地覆盖升级，用户数据保存在 `%LocalAppData%\Osmium` |
| Windows x64（便携测试） | `OsmiumX-Portable-win-x64-v*.zip` | 解压即用；在 `Osmium.exe` 同目录新建空文件 `portable.dat` 可隔离数据到 `OsmiumData\` |
| Windows ARM64 | `OsmiumX-Setup-win-arm64-v*.exe` / `Portable` | 适用于 Windows ARM64 设备 |
| Android | `OsmiumX-Android-arm64-v8a-v*.apk`（常规手机）<br>`OsmiumX-Android-x86_64-v*.apk`（模拟器/x86平板） | 通过 GitHub Actions 云端自动构建 |

> [!IMPORTANT]
> - OsmiumX 采用**独立语义化版本号**（如 `v0.1.0`），每次 Release 都会注明所同步的上游 Osmium 版本与提交。
> - 客户端内的「检查更新」指向本仓库 `MuYukk1/OsmiumX` 的 GitHub Releases，不会被上游官方自动更新覆盖。
> - 账号登录与云端中继默认兼容上游公开信令服务（也可在「设置 → 网络」填写自建信令服务器地址）；局域网直连与内置虚拟局域网模式完全免账号。
> - 独立发行的安装包**未使用上游官方 SignPath 代码签名证书**，Windows SmartScreen 首次运行可能提示未知发布者，请核对 Release 中的 `SHA256SUMS.txt` 后运行。

---

## 分支管理策略

| 分支 | 用途 |
| --- | --- |
| `master` | 纯净上游镜像，仅用于同步 `OsmiumRemote/Osmium` |
| `osmiumx` | OsmiumX 稳定分支，对外发布正式版 Release |
| `osmiumx-test` | OsmiumX 测试/开发分支，日常新改动与测试版构建 |

---

## 开源协议与第三方致谢

本项目严格遵循上游及第三方组件的开源许可证要求：

| 组件 | 协议 | 来源与说明 |
| --- | --- | --- |
| **Osmium（上游基础）** | [Apache License 2.0](./LICENSE) | [OsmiumRemote/Osmium](https://github.com/OsmiumRemote/Osmium)，原始版权声明与历史 MIT 迁移声明完整保留于 [NOTICE](./NOTICE) |
| **OsmiumX 衍生修改** | [Apache License 2.0](./LICENSE) | [MuYukk1/OsmiumX](https://github.com/MuYukk1/OsmiumX)，继续以 Apache-2.0 开源 |
| **EasyTier（内置虚拟组网）** | [LGPL-3.0](./assets/licenses/EasyTier-LGPL-3.0.txt) | [EasyTier/EasyTier](https://github.com/EasyTier/EasyTier)（`v2.7.2` 源码：[Tag v2.7.2](https://github.com/EasyTier/EasyTier/releases/tag/v2.7.2)）。以未修改的独立可执行程序方式放置于 `easytier/` 子目录并通过子进程/本地 RPC 调用，用户可独立查看或替换 |
| **其他第三方组件** | 详见发行包 `licenses/` | 包含 FFmpeg、SDL3、Opus、FluentSystemIcons、xterm.js、Wintun 等，均保留其各自原开源协议 |

详见 [LICENSE](./LICENSE) 与 [NOTICE](./NOTICE)。
