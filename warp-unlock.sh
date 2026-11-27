#!/usr/bin/env bash
# ==============================================================================
# v2rayN v4.0 - Instagram / 流媒体纯净出口双栈分流工具 (Cloudflare WARP Socks5)
# 支持: 开启 (默认) / --off 关闭 / --status 状态检查
# 同时兼容 Xray (VLESS-Reality) 与 Hysteria 2，热更新永久保留不丢失
# ==============================================================================
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
SKYBLUE='\033[0;36m'
PLAIN='\033[0m'

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    echo -e "${RED}[错误] 必须以 root 用户运行！${PLAIN}" >&2
    exit 1
fi

ACTION="on"
case "${1:-}" in
    --off|off|disable) ACTION="off" ;;
    --status|status) ACTION="status" ;;
    --on|on|enable|"") ACTION="on" ;;
    *)
        echo "用法: $0 [on|--off|--status]"
        exit 1
        ;;
esac

# Prefer integrated v4.0 library so both Xray & Hysteria 2 and ENV_FILE stay in sync
if [ -f /usr/local/lib/v2rayn/common.sh ] && [ -f /usr/local/lib/v2rayn/clash-template.sh ] && [ -f /etc/v2rayn_dualstack.env ]; then
    # shellcheck disable=SC1091
    source /usr/local/lib/v2rayn/common.sh
    # shellcheck disable=SC1091
    source /usr/local/lib/v2rayn/clash-template.sh
    v2rayn_warp_control "$ACTION"
    exit 0
fi

# Standalone fallback (for servers without v4.0 core library installed yet)
HY2_CFG="/etc/hysteria/config.yaml"

if [ "$ACTION" = "status" ]; then
    echo "warp-svc 状态: $(systemctl is-active warp-svc 2>/dev/null || echo inactive)"
    curl -fsS4m4 -x socks5h://127.0.0.1:40000 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null || true
    exit 0
fi

if [ "$ACTION" = "off" ]; then
    if command -v warp-cli >/dev/null 2>&1; then
        warp-cli --accept-tos disconnect >/dev/null 2>&1 || true
    fi
    systemctl stop warp-svc 2>/dev/null || true
    if [ -f "$HY2_CFG" ]; then
        sed -i '/^outbounds:/,$d' "$HY2_CFG"
        systemctl restart hysteria-server
    fi
    echo -e "${GREEN}[成功] 已关闭独立 WARP 分流。${PLAIN}"
    exit 0
fi

echo -e "${SKYBLUE}================================================================${PLAIN}"
echo -e "${GREEN}   正在部署 Cloudflare WARP Socks5 独立通道 (127.0.0.1:40000)...${PLAIN}"
echo -e "${SKYBLUE}================================================================${PLAIN}"

export DEBIAN_FRONTEND=noninteractive
if ! command -v warp-cli >/dev/null 2>&1; then
    arch=$(dpkg --print-architecture)
    # shellcheck disable=SC1091
    codename=$(source /etc/os-release 2>/dev/null && echo "${VERSION_CODENAME:-}")
    if [ -z "$codename" ]; then
        echo -e "${RED}[错误] 无法识别系统发行代号 (VERSION_CODENAME)。${PLAIN}" >&2
        exit 1
    fi
    mkdir -p /usr/share/keyrings /etc/apt/sources.list.d
    apt-get -o DPkg::Lock::Timeout=120 update -y >/dev/null 2>&1 || true
    apt-get -o DPkg::Lock::Timeout=120 install -y curl gnupg ca-certificates >/dev/null
    curl -fsSL https://pkg.cloudflareclient.com/pubkey.gpg | gpg --yes --dearmor --output /usr/share/keyrings/cloudflare-warp-archive-keyring.gpg
    echo "deb [arch=${arch} signed-by=/usr/share/keyrings/cloudflare-warp-archive-keyring.gpg] https://pkg.cloudflareclient.com/ ${codename} main" > /etc/apt/sources.list.d/cloudflare-client.list
    apt-get -o DPkg::Lock::Timeout=120 update -y >/dev/null
    apt-get -o DPkg::Lock::Timeout=120 install -y cloudflare-warp >/dev/null
fi

systemctl enable --now warp-svc >/dev/null 2>&1 || true
sleep 1
warp-cli --accept-tos disconnect >/dev/null 2>&1 || true
warp-cli --accept-tos registration new >/dev/null 2>&1 || warp-cli --accept-tos register >/dev/null 2>&1 || true
warp-cli --accept-tos mode proxy >/dev/null 2>&1 || warp-cli --accept-tos set-mode proxy >/dev/null 2>&1 || true
warp-cli --accept-tos proxy port 40000 >/dev/null 2>&1 || warp-cli --accept-tos set-proxy-port 40000 >/dev/null 2>&1 || true
warp-cli --accept-tos connect >/dev/null 2>&1 || true

i=0
warp_ok="false"
TRACE=""
while [ "$i" -lt 8 ]; do
    i=$((i + 1))
    TRACE=$(curl -fsS4m4 -x socks5h://127.0.0.1:40000 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null || true)
    if echo "$TRACE" | grep -q "warp=on"; then
        warp_ok="true"
        break
    fi
    sleep 1
done

if [ "$warp_ok" != "true" ]; then
    echo -e "${RED}[错误] WARP Socks5 未能接通，已中止修改 Hysteria 2 配置以防断网。${PLAIN}" >&2
    exit 1
fi

COLO=$(echo "$TRACE" | awk -F= '/^colo=/{print $2}')
LOC=$(echo "$TRACE" | awk -F= '/^loc=/{print $2}')
echo -e "${GREEN}   -> Cloudflare 纯净通道已接通！地区: ${LOC:-未知} (${COLO:-未知})${PLAIN}"

if [ -f "$HY2_CFG" ]; then
    sed -i '/^outbounds:/,$d' "$HY2_CFG"
    cat << 'HY2_APPEND' >> "$HY2_CFG"

outbounds:
  - name: direct
    type: direct
  - name: warp
    type: socks5
    socks5:
      addr: 127.0.0.1:40000

acl:
  inline:
    - reject(0.0.0.0/8)
    - reject(10.0.0.0/8)
    - reject(100.64.0.0/10)
    - reject(127.0.0.0/8)
    - reject(169.254.0.0/16)
    - reject(172.16.0.0/12)
    - reject(192.168.0.0/16)
    - reject(::1/128)
    - reject(fc00::/7)
    - reject(fe80::/10)
    - reject(localhost)
    - reject(suffix:metadata.google.internal)
    - reject(suffix:metadata.tencentyun.com)
    - warp(suffix:instagram.com)
    - warp(suffix:cdninstagram.com)
    - warp(suffix:threads.net)
    - warp(suffix:facebook.com)
    - warp(suffix:fbcdn.net)
    - direct(all)
HY2_APPEND
    systemctl restart hysteria-server
    echo -e "${GREEN}   -> Hysteria 2 服务已完成防 SSRF + WARP 分流重载！${PLAIN}"
fi

IG_CODE=$(curl -fsSL --compressed -m 6 -x socks5h://127.0.0.1:40000 -A "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36" "https://www.instagram.com/" 2>/dev/null | grep -o '"country_code":"[^"]*"' | head -n1 || echo '"country_code":"未知"')
echo -e "Instagram 国家识别码: ${GREEN}${IG_CODE}${PLAIN}"
