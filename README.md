<div align="center">

# ⚡ v2rayN 多厂商智能自适应双栈脚本 (v4.0 安全·稳定·急速旗舰版)

> **模块化重构架构：`TCP (VLESS-Reality + Vision)` + `UDP (Hysteria 2)` 单端口四层零冲突并发**  
> **SHA-256 证书指纹防 MITM • 双栈防 SSRF 路由阻断 • 独立链 UDP 端口跳跃 • 内存分档内核调优 • 一键全维体检**

[![License](https://img.shields.io/badge/license-MIT-blue.svg?style=flat-square)](LICENSE)
[![Release](https://img.shields.io/badge/release-v4.0.0-brightgreen.svg?style=flat-square)](https://github.com/zyjshb/v2rayN)
[![Platform](https://img.shields.io/badge/platform-Ubuntu%2020.04%2B%20%7C%20Debian%2011%2B-orange.svg?style=flat-square)](https://github.com/zyjshb/v2rayN)
[![Protocols](https://img.shields.io/badge/protocols-VLESS--Reality%20%7C%20Hysteria%202-success.svg?style=flat-square)](https://github.com/zyjshb/v2rayN)
[![Security](https://img.shields.io/badge/Security-PinSHA256%20%2B%20Anti--SSRF-blueviolet.svg?style=flat-square)](https://github.com/zyjshb/v2rayN)

[⚡ 快速开始](#-快速开始一键安装与热升级) • [🛡️ v4.0 核心升级亮点](#️-v40-安全稳定急速核心升级) • [🎯 双模式对比](#-两大模式调优对比) • [🛠️ 运维命令](#-v2rayn-运维控制台) • [📱 客户端指南](#-客户端配置指引)

</div>

---

## 🛡️ v4.0 安全·稳定·急速核心升级

1. **安全加固（消除中间人劫持与 SSRF 漏洞）**
   * **Hysteria 2 证书指纹固定 (`pinSHA256` / `fingerprint`)**：默认签发 365 天规范自签证书并自动提取 64 位 SHA-256 指纹注入 `hy2://` 链接与 Clash 配置（`skip-cert-verify: false`），杜绝中间人伪造证书窃取密码；支持 `--domain` 一键启用 ACME 真证书。
   * **伪装一致性对齐**：证书 CN 与 REALITY/Masquerade 目标域名统一，消除指纹矛盾。
   * **全栈防 SSRF 内网阻断**：Xray `routing` 与 Hysteria 2 `acl` 均内置阻断 `127.0.0.0/8`、私网 CIDR（`10/8`、`172.16/12`、`192.168/16`、`100.64/10`、`fc00::/7`）及云元数据地址（`169.254.169.254`、`metadata.tencentyun.com` 等）。
   * **Clash 控制器鉴权 & 严格文件权限**：为 `external-controller` 自动生成随机 `secret`，敏感配置与链接文件强制 `chmod 600`；UFW 对 SSH 端口启用 `ufw limit` 防暴力破解。

2. **极高稳定（彻底清除残留规则、假升级与系统误伤）**
   * **独立 NAT 链 (`V2RAYN_PORTHOP`) 端口跳跃**：切换端口时先整链卸载清空再重建，彻底解决旧版换端口后端口跳跃失效与旧规则泄漏的问题。
   * **原子校验与健康自检**：Xray 配置经 `jq` + `xray run -test` 验证通过才原子替换；重启后实测 TCP/UDP 端口真实监听，公网 IP 获取失败立即中止，绝不“假成功”。
   * **温和系统维护**：仅清理本项目自身 `99-v2rayn-*.conf`；用 `DPkg::Lock::Timeout=120` 替代 `pkill -9` 删锁；不再暴力 `chattr +i /etc/resolv.conf`；切除流氓监控时保留阿里云云助手 (`AssistDaemon`) 与腾讯云自动化助手 (`tat_agent`)。
   * **老版本无缝升级**：从 v3.x 热更新至 v4.0 自动保留端口、UUID/X25519 密钥与 WARP 解锁状态，并自动自愈旧版遗留配置。

3. **极致急速（科学释放吞吐，降低交互延迟）**
   * **真·分档 QUIC 窗口 + 内存自适应**：大内存海外 VPS 真正写入 Hysteria 2 `quic` 窗口（8M/16M 流窗口、20M/40M 连接窗口）跑满跨洋高 BDP 管道；1GB 小内存保守控窗防 GC 抖动。
   * **贴合本地宽带的 Brutal 档位**：默认 `50/300 Mbps` 并提供 `v2rayn bandwidth` 一键调档，避免低带宽用户盲目填 1000M 引发 Bufferbloat 拥塞丢包。
   * **内核与 Clash 降延迟调优**：修正 `rmem_default`、新增 `tcp_notsent_lowat = 16384` 与 `tcp_bbr` 模块自动探测；Clash 关闭无意义的 `find-process-mode: off` 节省 CPU，全链路默认接入 `🔄 智能故障回退(HY2优先)`。
   * **REALITY 目标站就近优选**：安装时自动检测候选站点的 TLS 1.3 + HTTP/2 握手延迟并择优绑定（也可用 `v2rayn sni` 随时重测）。

---

## ⚡ 快速开始：一键安装与热升级

### 1. 🤖 全智能总入口（推荐，自动识别宿主机并支持老版本无缝升级）
```bash
bash <(curl -fsSL https://raw.githubusercontent.com/zyjshb/v2rayN/main/install.sh)
```

常用参数组合：
```bash
# 老用户从 v3.x / v4.x 无感热升级（自动继承原方案、端口、密钥与 WARP 状态，并升级双核）
bash <(curl -fsSL https://raw.githubusercontent.com/zyjshb/v2rayN/main/install.sh) update

# 仅刷新配置，不重新下载 Xray / Hysteria 2 二进制
bash <(curl -fsSL https://raw.githubusercontent.com/zyjshb/v2rayN/main/install.sh) update --config-only

# 强制指定方案
bash <(curl -fsSL https://raw.githubusercontent.com/zyjshb/v2rayN/main/install.sh) --cn
bash <(curl -fsSL https://raw.githubusercontent.com/zyjshb/v2rayN/main/install.sh) --overseas

# 锁定 Git 标签/提交版本运行（生产环境推荐）
bash <(curl -fsSL https://raw.githubusercontent.com/zyjshb/v2rayN/v4.0.0/install.sh) --ref v4.0.0

# 为 Hysteria 2 启用 ACME 真实 CA 证书（需提前将域名 A 记录解析到本机并开放 80/443）
bash <(curl -fsSL https://raw.githubusercontent.com/zyjshb/v2rayN/main/install.sh) --overseas --domain hy2.example.com --email admin@example.com
```

### 2. 🇨🇳 / 🌍 专用直装入口
```bash
# 国内主流云海外机（阿里云 / 腾讯云 / 华为云）
bash <(curl -fsSL https://raw.githubusercontent.com/zyjshb/v2rayN/main/install-cn.sh)

# 海外常规 VPS（RackNerd / DMIT / 搬瓦工 / Claw / Akile / Vultr）
bash <(curl -fsSL https://raw.githubusercontent.com/zyjshb/v2rayN/main/install-overseas.sh)
```

### 3. 🎵 Instagram / Meta 双栈 WARP 纯净出口解锁（可选）
```bash
# 安装/开启（自动同步写入 Xray + Hysteria 2 双栈，热更新永久保留）
bash <(curl -fsSL https://raw.githubusercontent.com/zyjshb/v2rayN/main/warp-unlock.sh)
```

---

## 🎯 两大模式调优对比

| 调优维度 | 🇨🇳 国内主流云特调版 (`install-cn.sh`) | 🌍 海外主流 VPS 特调版 (`install-overseas.sh`) |
| :--- | :--- | :--- |
| **适配厂商** | 阿里云、腾讯云、华为云等出海轻量/ECS | RackNerd、DMIT、搬瓦工、Claw、Akile、Vultr 等 |
| **监控与运维** | 切除 `Aegis` / `YunJing` 等探针，保留云助手 (`AssistDaemon`/`tat_agent`) | 极简纯净模式 |
| **Hysteria 2 策略** | 平滑 **QUIC-BBR** (`ignoreClientBandwidth: true`)，严防 1Mbps 令牌桶限速 | **Brutal 1Gbps 抗丢包** + 内存自适应 QUIC 流控窗口 |
| **UDP 端口跳跃** | 关闭（避免高频变端口触发云盾风控） | 开启（独立 `V2RAYN_PORTHOP` NAT 链 `20000-50000`） |
| **安全基线** | `pinSHA256` 指纹固定 / ACME、双栈防 SSRF、UFW SSH 限速 | 同左 |
| **客户端默认组** | `🔄 智能故障回退(HY2优先)` -> Hy2 BBR / VLESS-Reality | `🔄 智能故障回退(HY2优先)` -> Hy2 直连 / 端口跳跃 / VLESS-Reality |

---

## 🛠️ `v2rayn` 运维控制台

安装完成后在终端运行 **`v2rayn`** 即可进入交互菜单，或直接使用命令行子指令：

```bash
v2rayn              # 打开交互式运维菜单
v2rayn doctor       # 一键深度体检（内核/BBR/内存/监听端口/NAT跳跃链/UFW/证书/SNI延时/WARP）
v2rayn links        # 查看节点链接、SHA-256 指纹与 Clash 控制密钥
v2rayn clash        # 输出完整 Clash Verge YAML 配置
v2rayn port         # 原子更换随机主端口（自动重建独立跳跃链、UFW 规则与 Clash 配置）
v2rayn bandwidth    # 调整客户端 Brutal 宽带期望档位（如: v2rayn bandwidth 50 300）
v2rayn sni          # 自动重测优选或手动指定 REALITY 伪装目标站（如: v2rayn sni auto）
v2rayn cert         # 轮换 Hysteria 2 证书并刷新指纹与客户端配置
v2rayn warp         # 管理 WARP 双栈分流（v2rayn warp on / off / status）
v2rayn status       # 查看 Xray 与 Hysteria 2 服务实时状态
v2rayn restart      # 重启服务并校验端口监听
v2rayn upgrade      # 从 GitHub 热升级脚本与 Xray / Hysteria 2 双核
v2rayn uninstall    # 洁净卸载代理服务、规则与配置（保留 SSH 防火墙规则）
```

---

## 📱 客户端配置指引

1. **Clash Verge / Mihomo（推荐）**：
   * 直接运行 `v2rayn clash` 复制输出保存为本地配置并导入，**已自动包含 SHA-256 指纹校验、API Secret、防 DoH 回环与自动故障回退组**。
   * 只有官方 `hy2://` 链接时，也可配合通用模板：[`clash_hysteria2_template.yaml`](clash_hysteria2_template.yaml) 与图文教程 [`HOW_TO_USE_CLASH_TEMPLATE.md`](HOW_TO_USE_CLASH_TEMPLATE.md)。
2. **v2rayN (Windows)**：
   * 复制 `v2rayn links` 中的 `vless://` 和 `hy2://` 链接导入；
   * 测试 Hysteria 2 延迟请使用 **“测试真实延迟 (Ctrl+O)”**（普通 Tcping 不支持纯 UDP）。

---

## 📄 开源许可证

本项目基于 [MIT License](LICENSE) 开源。
