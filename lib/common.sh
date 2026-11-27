#!/usr/bin/env bash
# ==============================================================================
# v2rayN v4.0 - Core Engine Library
# Safe, Stable, High-Throughput Dual-Stack (VLESS-Reality + Hysteria 2)
# ==============================================================================

VERSION="v4.0.0"
REPO_OWNER="zyjshb"
REPO_NAME="v2rayN"
REPO_REF="${V2RAYN_REF:-main}"
REPO_BASE="https://raw.githubusercontent.com/${REPO_OWNER}/${REPO_NAME}/${REPO_REF}"

LIB_INSTALL_DIR="/usr/local/lib/v2rayn"
ENV_FILE="/etc/v2rayn_dualstack.env"
LINKS_FILE="/root/node_links.txt"
CLASH_FILE="/root/clash_verge.yaml"
XRAY_CFG="/usr/local/etc/xray/config.json"
HY2_CFG="/etc/hysteria/config.yaml"
PORTHOP_SCRIPT="/usr/local/bin/v2rayn-porthop-apply"
PORTHOP_SERVICE="/etc/systemd/system/v2rayn-porthop.service"
SYSCTL_FILE="/etc/sysctl.d/99-v2rayn-optimize.conf"
RESOLVED_CONF="/etc/systemd/resolved.conf.d/99-v2rayn-dns.conf"
HOP_START_DEFAULT=20000
HOP_END_DEFAULT=50000

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
SKYBLUE='\033[0;36m'
PURPLE='\033[0;35m'
PLAIN='\033[0m'

log_info() { echo -e "${SKYBLUE}$*${PLAIN}"; }
log_ok() { echo -e "${GREEN}$*${PLAIN}"; }
log_warn() { echo -e "${YELLOW}$*${PLAIN}"; }
log_err() { echo -e "${RED}$*${PLAIN}" >&2; }

WORK_TMP="${WORK_TMP:-}"

ensure_work_tmp() {
    if [ -z "${WORK_TMP:-}" ] || [ ! -d "${WORK_TMP:-}" ]; then
        WORK_TMP="$(mktemp -d /tmp/v2rayn.XXXXXX)"
    fi
}

cleanup_work_tmp() {
    if [ -n "${WORK_TMP:-}" ] && [ -d "${WORK_TMP:-}" ]; then
        rm -rf "${WORK_TMP}"
    fi
}

require_root() {
    if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
        log_err "[错误] 此脚本必须以 root 用户运行！"
        exit 1
    fi
}

check_system_compat() {
    local os_id="" os_like=""
    if [ -f /etc/os-release ]; then
        # shellcheck disable=SC1091
        source /etc/os-release
        os_id="${ID:-}"
        os_like="${ID_LIKE:-}"
    fi

    if ! echo "${os_id} ${os_like}" | grep -qiE '(debian|ubuntu)'; then
        log_err "[错误] 当前系统 (${os_id:-未知}) 暂不支持。本脚本仅适配 Debian 11+ / Ubuntu 20.04+。"
        exit 1
    fi

    if ! command -v apt-get >/dev/null 2>&1; then
        log_err "[错误] 未检测到 apt-get 包管理器，无法继续。"
        exit 1
    fi

    if ! command -v systemctl >/dev/null 2>&1 || [ ! -d /run/systemd/system ]; then
        log_err "[错误] 当前系统未运行 systemd，本脚本依赖 systemd 守护服务。"
        exit 1
    fi
}

ensure_dependencies() {
    local missing=0
    local cmd
    for cmd in curl wget openssl jq unzip ss iptables ufw qrencode gpg; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing=1
            break
        fi
    done

    if [ ! -f /etc/ssl/certs/ca-certificates.crt ]; then
        missing=1
    fi

    if [ "$missing" -eq 1 ]; then
        log_info "[前置] 正在安全检查并安装基础运行依赖..."
        export DEBIAN_FRONTEND=noninteractive
        if ! apt-get -o DPkg::Lock::Timeout=120 update -y >/dev/null 2>&1; then
            log_warn "[提示] apt update 部分源返回警告，继续尝试安装必要包..."
        fi
        if ! apt-get -o DPkg::Lock::Timeout=120 install -y \
            curl wget openssl jq unzip ca-certificates iproute2 iptables ufw qrencode gnupg >/dev/null; then
            log_err "[错误] 依赖包安装失败！请检查网络、DNS 或手动等待 apt 进程结束后重试。"
            exit 1
        fi
    fi

    for cmd in curl openssl jq unzip ss iptables; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            log_err "[错误] 关键命令 ${cmd} 缺失，无法继续安装。"
            exit 1
        fi
    done
}

detect_runtime_resources() {
    TOTAL_RAM=$(free -m | awk '/Mem:/{print $2}')
    CPU_ARCH=$(dpkg --print-architecture 2>/dev/null || uname -m)

    HAS_IPV6="false"
    BIND_V6_ONLY=$(sysctl -n net.ipv6.bindv6only 2>/dev/null || echo "1")
    if command -v ip >/dev/null 2>&1 && ip -6 addr show scope global 2>/dev/null | grep -q 'inet6 '; then
        HAS_IPV6="true"
    fi
}

detect_cloud_environment() {
    IS_CN_CLOUD="false"
    DETECTED_VENDOR="海外常规 VPS 宿主机"
    REASON="标准 KVM 虚拟化与干净宿主系统"

    if curl -fsS -m 1 http://100.100.100.200/latest/meta-data/ >/dev/null 2>&1; then
        IS_CN_CLOUD="true"
        DETECTED_VENDOR="阿里云 (Alibaba Cloud)"
        REASON="命中阿里云专属元数据通道，具有云盾常驻与动态令牌桶 QoS 机制"
    elif curl -fsS -m 1 http://metadata.tencentyun.com/latest/meta-data/ >/dev/null 2>&1; then
        IS_CN_CLOUD="true"
        DETECTED_VENDOR="腾讯云 (Tencent Cloud)"
        REASON="命中腾讯云专属元数据通道，具有云镜与组件监控风控机制"
    fi

    local sys_vendor product_name
    sys_vendor=$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null || true)
    product_name=$(cat /sys/class/dmi/id/product_name 2>/dev/null || true)
    if echo "${sys_vendor}${product_name}" | grep -qiE "Alibaba|Aliyun"; then
        IS_CN_CLOUD="true"
        DETECTED_VENDOR="阿里云 (Alibaba Cloud)"
        REASON="DMI 识别为阿里云定制宿主机"
    elif echo "${sys_vendor}${product_name}" | grep -qiE "Tencent"; then
        IS_CN_CLOUD="true"
        DETECTED_VENDOR="腾讯云 (Tencent Cloud)"
        REASON="DMI 识别为腾讯云定制宿主机"
    elif echo "${sys_vendor}${product_name}" | grep -qiE "Huawei"; then
        IS_CN_CLOUD="true"
        DETECTED_VENDOR="华为云 (Huawei Cloud)"
        REASON="DMI 识别为华为云定制宿主机"
    fi

    if pgrep -f "AliYunDun|aegis|YunJing|barad_agent|hostguard|tat_agent" >/dev/null 2>&1; then
        IS_CN_CLOUD="true"
        if [ "$DETECTED_VENDOR" = "海外常规 VPS 宿主机" ]; then
            DETECTED_VENDOR="国内云出海机型 (检测到活跃云监控进程)"
            REASON="发现常驻主机监控探针，需切除监控探针并应用防 QoS 锁速策略"
        fi
    fi

    detect_runtime_resources
}

is_valid_ipv4() {
    local ip="$1"
    if [[ ! "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        return 1
    fi
    local IFS='.'
    local -a octets
    read -ra octets <<< "$ip"
    local o
    for o in "${octets[@]}"; do
        if [ "$o" -gt 255 ]; then
            return 1
        fi
    done
    return 0
}

detect_public_ip() {
    local candidate="" url
    for url in "https://api.ipify.org" "https://icanhazip.com" "https://ifconfig.me" "https://ip.sb"; do
        candidate=$(curl -fsS4m5 "$url" 2>/dev/null | tr -d '[:space:]' || true)
        if is_valid_ipv4 "$candidate"; then
            SERVER_IP="$candidate"
            break
        fi
        candidate=""
    done

    if [ -z "${SERVER_IP:-}" ] || ! is_valid_ipv4 "${SERVER_IP:-}"; then
        log_err "[错误] 无法获取本机公网 IPv4 地址，已中止写入错误配置。请检查服务器出网连通性与 DNS。"
        exit 1
    fi

    SERVER_IPV6=""
    if [ "${HAS_IPV6:-false}" = "true" ]; then
        local v6_candidate=""
        v6_candidate=$(curl -fsS6m3 "https://api64.ipify.org" 2>/dev/null | tr -d '[:space:]' || true)
        if [[ "$v6_candidate" == *:* ]] && [ "$v6_candidate" != "::1" ]; then
            SERVER_IPV6="$v6_candidate"
        fi
    fi
}

set_edition_profile() {
    local target="${1:-overseas}"
    case "$target" in
        1|cn|CN_CLOUD)
            EDITION="国内主流云特调版 (轻量隐匿·防QoS锁速·极速内存版)"
            EDITION_TAG="CN_CLOUD"
            DEFAULT_SNI="www.apple.com"
            CLIENT_FP="safari"
            ENABLE_PORTHOP="false"
            PORT_MIN=20000
            PORT_MAX=60000
            HOP_START="${HOP_START:-$HOP_START_DEFAULT}"
            HOP_END="${HOP_END:-$HOP_END_DEFAULT}"
            ;;
        *)
            EDITION="海外主流 VPS 特调版 (千兆狂暴·端口跳跃·晚高峰抗丢包版)"
            EDITION_TAG="OVERSEAS_GIGA"
            DEFAULT_SNI="www.microsoft.com"
            CLIENT_FP="chrome"
            ENABLE_PORTHOP="true"
            PORT_MIN=50001
            PORT_MAX=60000
            HOP_START="${HOP_START:-$HOP_START_DEFAULT}"
            HOP_END="${HOP_END:-$HOP_END_DEFAULT}"
            ;;
    esac
}

generate_free_port() {
    local exclude_port="${1:-}"
    local port attempt=0
    while [ "$attempt" -lt 100 ]; do
        attempt=$((attempt + 1))
        port=$(shuf -i "${PORT_MIN}-${PORT_MAX}" -n 1)
        if [ -n "$exclude_port" ] && [ "$port" = "$exclude_port" ]; then
            continue
        fi
        if ! ss -tuln | awk '{print $5}' | grep -qE ":${port}$"; then
            echo "$port"
            return 0
        fi
    done
    log_err "[错误] 在区间 ${PORT_MIN}-${PORT_MAX} 内未找到可用空闲端口。"
    exit 1
}

load_env_safe() {
    if [ -f "$ENV_FILE" ]; then
        # shellcheck disable=SC1090
        source "$ENV_FILE"
        return 0
    fi
    return 1
}

extract_existing_config() {
    local target_tag="$EDITION_TAG"
    local target_fp="$CLIENT_FP"
    local target_porthop="$ENABLE_PORTHOP"
    local found="false"

    if [ -f "$ENV_FILE" ]; then
        # shellcheck disable=SC1090
        source "$ENV_FILE"
        found="true"
    elif [ -f "$XRAY_CFG" ] && [ -f "$HY2_CFG" ]; then
        PORT=$(jq -r '.inbounds[0].port // empty' "$XRAY_CFG" 2>/dev/null || true)
        UUID=$(jq -r '.inbounds[0].settings.clients[0].id // empty' "$XRAY_CFG" 2>/dev/null || true)
        PRIVATE_KEY=$(jq -r '.inbounds[0].streamSettings.realitySettings.privateKey // empty' "$XRAY_CFG" 2>/dev/null || true)
        SHORT_ID=$(jq -r '.inbounds[0].streamSettings.realitySettings.shortIds[0] // empty' "$XRAY_CFG" 2>/dev/null || true)
        SNI_DOMAIN=$(jq -r '.inbounds[0].streamSettings.realitySettings.serverNames[0] // empty' "$XRAY_CFG" 2>/dev/null || true)
        HY2_PASS=$(awk '/auth:/,0 {if ($1 == "password:") {print $2; exit}}' "$HY2_CFG" | tr -d "' \"\\r\\n" || true)

        if [ -f "$LINKS_FILE" ]; then
            PUBLIC_KEY=$(grep -oP 'pbk=\K[^&]+' "$LINKS_FILE" 2>/dev/null | head -n1 | tr -d '\r\n' || true)
            HY2_SNI=$(grep -oP 'hy2://[^\n]+sni=\K[^&#]+' "$LINKS_FILE" 2>/dev/null | head -n1 | tr -d '\r\n' || true)
        fi
        if [ -z "${PUBLIC_KEY:-}" ] && [ -n "${PRIVATE_KEY:-}" ] && [ -x /usr/local/bin/xray ]; then
            local x25519_derive
            x25519_derive=$(/usr/local/bin/xray x25519 -i "$PRIVATE_KEY" 2>/dev/null || true)
            PUBLIC_KEY=$(echo "$x25519_derive" | awk -F':' '/Public|Password/{print $2}' | tr -d ' \r\n')
        fi
        found="true"
    fi

    if [ "$found" != "true" ]; then
        return 1
    fi

    EDITION_TAG="$target_tag"
    CLIENT_FP="$target_fp"
    ENABLE_PORTHOP="$target_porthop"
    HOP_START="${HOP_START:-$HOP_START_DEFAULT}"
    HOP_END="${HOP_END:-$HOP_END_DEFAULT}"
    SNI_DOMAIN="${SNI_DOMAIN:-$DEFAULT_SNI}"
    HY2_SNI="${HY2_SNI:-$SNI_DOMAIN}"
    SHORT_ID="${SHORT_ID:-$(openssl rand -hex 5)}"
    CLASH_SECRET="${CLASH_SECRET:-$(openssl rand -hex 16)}"
    CLIENT_UP_MBPS="${CLIENT_UP_MBPS:-50}"
    CLIENT_DOWN_MBPS="${CLIENT_DOWN_MBPS:-300}"
    CERT_MODE="${CERT_MODE:-selfsigned}"
    ACME_DOMAIN="${ACME_DOMAIN:-}"
    ACME_EMAIL="${ACME_EMAIL:-}"
    CLASH_IPV6="${CLASH_IPV6:-false}"

    if [ -z "${WARP_UNLOCK:-}" ]; then
        if [ -f "$HY2_CFG" ] && grep -q '127\.0\.0\.1:40000' "$HY2_CFG" 2>/dev/null && systemctl is-active --quiet warp-svc 2>/dev/null; then
            WARP_UNLOCK="true"
        else
            WARP_UNLOCK="false"
        fi
    fi

    if [ -n "${PORT:-}" ] && [ -n "${UUID:-}" ] && [ -n "${PRIVATE_KEY:-}" ] && [ -n "${PUBLIC_KEY:-}" ] && [ -n "${HY2_PASS:-}" ]; then
        if [ "$ENABLE_PORTHOP" = "true" ] && [ "$PORT" -ge "$HOP_START" ] && [ "$PORT" -le "$HOP_END" ]; then
            local old_overlap_port="$PORT"
            PORT=$(generate_free_port "$old_overlap_port")
            log_warn "[迁移提示] 检测到原端口 ${old_overlap_port} 位于 UDP 跳跃段 ${HOP_START}-${HOP_END} 内，已自动调整主端口为 ${PORT}。"
            MIGRATED_OLD_PORT="$old_overlap_port"
        fi
        return 0
    fi

    return 1
}

configure_journald_and_swap() {
    mkdir -p /etc/systemd/journald.conf.d
    cat << 'JRNL_EOF' > /etc/systemd/journald.conf.d/99-limit.conf
[Journal]
SystemMaxUse=50M
RuntimeMaxUse=30M
JRNL_EOF
    systemctl restart systemd-journald 2>/dev/null || true

    local total_swap avail_mb
    total_swap=$(free -m | awk '/Swap:/{print $2}')
    if [ "${TOTAL_RAM:-0}" -le 1200 ] && [ "${total_swap:-0}" -lt 512 ]; then
        avail_mb=$(df -Pm / | awk 'NR==2{print $4}')
        if [ "${avail_mb:-0}" -ge 2048 ]; then
            log_warn "   -> 检测到物理内存为 ${TOTAL_RAM}MB，自动挂载 1GB 紧凑 Swap 防止高并发 OOM..."
            swapoff /swapfile 2>/dev/null || true
            rm -f /swapfile 2>/dev/null || true
            if ! fallocate -l 1G /swapfile 2>/dev/null; then
                dd if=/dev/zero of=/swapfile bs=1M count=1024 status=none 2>/dev/null || true
            fi
            if [ -f /swapfile ]; then
                chmod 600 /swapfile
                mkswap /swapfile >/dev/null 2>&1 || true
                swapon /swapfile 2>/dev/null || true
                if ! grep -q '^/swapfile ' /etc/fstab 2>/dev/null; then
                    echo '/swapfile none swap sw 0 0' >> /etc/fstab
                fi
            fi
        else
            log_warn "   -> 根分区剩余空间不足 2GB (${avail_mb}MB)，跳过 Swap 创建以防磁盘爆满。"
        fi
    fi
}

clean_cn_cloud_monitors() {
    log_info "[1/7] 正在对国内云厂商进行安全瘦身：切除云盾、云镜监控探针（保留云助手运维通道）..."

    systemctl stop aegis hostguard aliyun-service barad_agent sgagent 2>/dev/null || true
    systemctl disable aegis hostguard aliyun-service barad_agent sgagent 2>/dev/null || true
    systemctl mask aegis hostguard aliyun-service barad_agent sgagent 2>/dev/null || true

    [ -f /usr/local/aegis/aegis_update/uninstall.sh ] && bash /usr/local/aegis/aegis_update/uninstall.sh >/dev/null 2>&1 || true
    [ -f /usr/local/aegis/aegis_client/uninstall.sh ] && bash /usr/local/aegis/aegis_client/uninstall.sh >/dev/null 2>&1 || true
    [ -f /usr/local/qcloud/stargate/admin/uninstall.sh ] && bash /usr/local/qcloud/stargate/admin/uninstall.sh >/dev/null 2>&1 || true
    [ -f /usr/local/qcloud/YunJing/uninst.sh ] && bash /usr/local/qcloud/YunJing/uninst.sh >/dev/null 2>&1 || true
    [ -f /usr/local/qcloud/monitor/barad/admin/uninstall.sh ] && bash /usr/local/qcloud/monitor/barad/admin/uninstall.sh >/dev/null 2>&1 || true

    pkill -9 -f "AliYunDun|AliYunDunUpdate|AliYunDunMonitor|YunJing|barad_agent|sgagent|hostguard" 2>/dev/null || true
    rm -rf /usr/local/aegis /usr/local/qcloud/YunJing /usr/local/qcloud/stargate /usr/local/qcloud/monitor /etc/init.d/aegis /etc/init.d/barad_agent 2>/dev/null || true
    systemctl daemon-reload
    log_ok "   -> 监控探针已安全清理（已保留 AssistDaemon / tat_agent 与用户已有 WARP 组件）。"
}

configure_dns_safely() {
    log_info "[2/7] 正在配置持久化抗污染 DNS（自动修复旧版锁定状态）..."

    # Self-heal immutable flag left by v3.x scripts
    chattr -i /etc/resolv.conf 2>/dev/null || true

    if systemctl is-active --quiet systemd-resolved 2>/dev/null; then
        mkdir -p /etc/systemd/resolved.conf.d
        if [ "$EDITION_TAG" = "CN_CLOUD" ]; then
            cat << 'RESOLVED_CN' > "$RESOLVED_CONF"
[Resolve]
FallbackDNS=223.5.5.5 119.29.29.29 1.1.1.1 8.8.8.8
RESOLVED_CN
        else
            cat << 'RESOLVED_GLOBAL' > "$RESOLVED_CONF"
[Resolve]
DNS=1.1.1.1 8.8.8.8 2606:4700:4700::1111 2001:4860:4860::8888
FallbackDNS=1.0.0.1 8.8.4.4
RESOLVED_GLOBAL
        fi

        if [ ! -L /etc/resolv.conf ] && [ -f /run/systemd/resolve/stub-resolv.conf ]; then
            [ -f /etc/resolv.conf ] && cp -a /etc/resolv.conf /etc/resolv.conf.v2rayn.bak 2>/dev/null || true
            ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
        fi
        systemctl restart systemd-resolved 2>/dev/null || true
    else
        if ! getent hosts github.com >/dev/null 2>&1; then
            [ -f /etc/resolv.conf ] && cp -a /etc/resolv.conf /etc/resolv.conf.v2rayn.bak 2>/dev/null || true
            if [ "$EDITION_TAG" = "CN_CLOUD" ]; then
                cat << 'DNS_CN' > /etc/resolv.conf
nameserver 223.5.5.5
nameserver 1.1.1.1
nameserver 8.8.8.8
DNS_CN
            else
                cat << 'DNS_GLOBAL' > /etc/resolv.conf
nameserver 1.1.1.1
nameserver 8.8.8.8
DNS_GLOBAL
            fi
        fi
    fi
}

apply_kernel_sysctl() {
    log_info "[3/7] 正在按物理内存 (${TOTAL_RAM}MB) 分档应用内核网络栈调优..."

    # Remove ONLY files managed by this project (never wildcard 99-*.conf)
    rm -f /etc/sysctl.d/99-cn-cloud-optimize.conf \
          /etc/sysctl.d/99-overseas-giga-optimize.conf \
          /etc/sysctl.d/99-v2rayn-*.conf 2>/dev/null || true

    modprobe tcp_bbr 2>/dev/null || true
    local avail_cc="" bbr_block=""
    avail_cc=$(cat /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null || true)
    if echo "$avail_cc" | grep -qw "bbr"; then
        bbr_block=$'net.core.default_qdisc = fq\nnet.ipv4.tcp_congestion_control = bbr'
    else
        log_warn "   -> 警告：当前内核暂不支持 BBR（可用拥塞算法: ${avail_cc:-未知}），已保留系统默认算法并应用其余调优。"
    fi

    local rmem_max tcp_max rmem_default somaxconn syn_backlog tw_buckets netdev_backlog
    if [ "${TOTAL_RAM:-0}" -le 1200 ]; then
        rmem_max=16777216
        tcp_max=16777216
        rmem_default=262144
        somaxconn=16384
        syn_backlog=8192
        tw_buckets=262144
        netdev_backlog=16384
    elif [ "$EDITION_TAG" = "CN_CLOUD" ]; then
        rmem_max=16777216
        tcp_max=16777216
        rmem_default=524288
        somaxconn=32768
        syn_backlog=16384
        tw_buckets=524288
        netdev_backlog=32768
    else
        if [ "${TOTAL_RAM:-0}" -ge 3500 ]; then
            rmem_max=67108864
        else
            rmem_max=33554432
        fi
        tcp_max=33554432
        rmem_default=1048576
        somaxconn=32768
        syn_backlog=32768
        tw_buckets=524288
        netdev_backlog=65536
    fi

    cat << SYSCTL_EOF > "$SYSCTL_FILE"
# Managed by v2rayN ${VERSION} (${EDITION_TAG})
${bbr_block}
net.core.rmem_max = ${rmem_max}
net.core.wmem_max = ${rmem_max}
net.core.rmem_default = ${rmem_default}
net.core.wmem_default = ${rmem_default}
net.ipv4.tcp_rmem = 4096 87380 ${tcp_max}
net.ipv4.tcp_wmem = 4096 65536 ${tcp_max}
net.ipv4.udp_rmem_min = 16384
net.ipv4.udp_wmem_min = 16384
net.core.netdev_max_backlog = ${netdev_backlog}
net.core.somaxconn = ${somaxconn}
net.ipv4.tcp_max_syn_backlog = ${syn_backlog}
net.ipv4.tcp_max_tw_buckets = ${tw_buckets}
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_notsent_lowat = 16384
fs.file-max = 1048576
vm.swappiness = 10
SYSCTL_EOF

    sysctl -p "$SYSCTL_FILE" >/dev/null 2>&1 || sysctl --system >/dev/null 2>&1 || true
    log_ok "   -> 内核参数就绪 (rmem_max=$((rmem_max / 1048576))MB, rmem_default=$((rmem_default / 1024))KB, notsent_lowat=16KB)。"
}

run_verified_remote_script() {
    local url="$1"
    local name="$2"
    shift 2
    ensure_work_tmp
    local tmp_script="${WORK_TMP}/${name}.sh"
    if ! curl -fsSL "$url" -o "$tmp_script"; then
        log_err "[错误] 下载 ${name} 安装脚本失败: ${url}"
        exit 1
    fi
    if [ ! -s "$tmp_script" ] || ! bash -n "$tmp_script" 2>/dev/null; then
        log_err "[错误] ${name} 脚本内容异常或未通过 Bash 语法校验，已拒绝执行。"
        exit 1
    fi
    bash "$tmp_script" "$@" >/dev/null
}

install_or_upgrade_cores() {
    local core_action="${1:-upgrade}"
    log_info "[4/7] 正在同步 Xray-core 与 Hysteria 2 官方内核 (${core_action})..."

    if [ "$core_action" = "config-only" ] && [ -x /usr/local/bin/xray ] && [ -x /usr/local/bin/hysteria ]; then
        log_ok "   -> 已启用 --config-only，跳过二进制下载，直接重构配置。"
        return 0
    fi

    run_verified_remote_script "https://github.com/XTLS/Xray-install/raw/main/install-release.sh" "xray-install" install
    run_verified_remote_script "https://get.hy2.sh/" "hy2-install"

    if [ ! -x /usr/local/bin/xray ] || [ ! -x /usr/local/bin/hysteria ]; then
        log_err "[错误] 核心组件安装后未找到可执行文件 (/usr/local/bin/xray 或 /usr/local/bin/hysteria)。"
        exit 1
    fi
    log_ok "   -> 双核就绪: $(/usr/local/bin/xray version 2>/dev/null | awk 'NR==1{print $1, $2}' || echo 'xray') | $(/usr/local/bin/hysteria version 2>/dev/null | awk '/Version:/{print $2; exit}' || echo 'hysteria2')"
}

select_best_reality_sni() {
    local candidates best_host="" best_us=99999999 host probe ver time_s us
    if [ "$EDITION_TAG" = "CN_CLOUD" ]; then
        candidates="www.apple.com www.icloud.com addons.mozilla.org www.microsoft.com"
    else
        candidates="www.microsoft.com www.apple.com addons.mozilla.org aws.amazon.com dl.google.com"
    fi

    log_info "   -> 正在探测支持 TLS 1.3 + HTTP/2 的低延迟 REALITY 目标站..." >&2
    for host in $candidates; do
        probe=$(curl -fsSI --tlsv1.3 --http2 --connect-timeout 2 --max-time 3 -o /dev/null -w '%{http_version} %{time_connect}' "https://${host}/" 2>/dev/null || true)
        ver=$(echo "$probe" | awk '{print $1}')
        time_s=$(echo "$probe" | awk '{print $2}')
        if [[ "$ver" == 2* ]] && [ -n "$time_s" ]; then
            us=$(awk -v t="$time_s" 'BEGIN{printf "%d", t * 1000000}')
            if [ "$us" -gt 0 ] && [ "$us" -lt "$best_us" ]; then
                best_us="$us"
                best_host="$host"
            fi
        fi
    done

    if [ -n "$best_host" ]; then
        local ms
        ms=$(awk -v u="$best_us" 'BEGIN{printf "%.1f", u / 1000}')
        log_ok "   -> 优选 REALITY 伪装目标: ${best_host} (TCP+TLS 握手耗时 ${ms}ms)" >&2
        echo "$best_host"
    else
        log_warn "   -> 自动优选探测超时，回退默认目标站: ${DEFAULT_SNI}" >&2
        echo "$DEFAULT_SNI"
    fi
}

ensure_hy2_certificate() {
    local force_regen="${1:-false}"
    log_info "[5/7] 正在校验 TLS 证书与 SHA-256 指纹固定..."

    if [ "${CERT_MODE:-selfsigned}" = "acme" ]; then
        if [ -z "${ACME_DOMAIN:-}" ]; then
            log_err "[错误] ACME 模式必须提供域名 (--domain <example.com>)。"
            exit 1
        fi
        HY2_SNI="$ACME_DOMAIN"
        HY2_CERT_SHA256=""
        log_ok "   -> 已配置 Hysteria 2 原生 ACME 自动证书 (${ACME_DOMAIN})，客户端将开启严格 CA 校验。"
        return 0
    fi

    HY2_SNI="${HY2_SNI:-$SNI_DOMAIN}"
    mkdir -p /etc/hysteria

    local need_regen="false"
    if [ "$force_regen" = "true" ] || [ ! -f /etc/hysteria/server.crt ] || [ ! -f /etc/hysteria/server.key ]; then
        need_regen="true"
    elif ! openssl x509 -checkend 2592000 -noout -in /etc/hysteria/server.crt >/dev/null 2>&1; then
        log_warn "   -> 检测到现有 Hysteria 2 证书将在 30 天内过期或已失效，自动续签 365 天新证书..."
        need_regen="true"
    fi

    if [ "$need_regen" = "true" ]; then
        openssl ecparam -name prime256v1 -genkey -noout -out /etc/hysteria/server.key 2>/dev/null
        openssl req -new -x509 \
            -key /etc/hysteria/server.key \
            -out /etc/hysteria/server.crt \
            -subj "/CN=${HY2_SNI}" \
            -addext "subjectAltName=DNS:${HY2_SNI}" \
            -addext "keyUsage=digitalSignature,keyEncipherment" \
            -addext "extendedKeyUsage=serverAuth" \
            -days 365 2>/dev/null
    fi

    chown -R hysteria:hysteria /etc/hysteria 2>/dev/null || true
    chmod 755 /etc/hysteria
    chmod 644 /etc/hysteria/server.crt
    chmod 600 /etc/hysteria/server.key

    HY2_CERT_SHA256=$(openssl x509 -noout -fingerprint -sha256 -in /etc/hysteria/server.crt | awk -F= '{print $2}' | tr -d ': \r\n' | tr 'A-F' 'a-f')
    if [ "${#HY2_CERT_SHA256}" -ne 64 ]; then
        log_err "[错误] 计算 Hysteria 2 证书 SHA-256 指纹失败。"
        exit 1
    fi
    log_ok "   -> 证书指纹已锁定 (SHA-256): ${HY2_CERT_SHA256:0:16}...${HY2_CERT_SHA256:48:16}"
}

render_xray_config() {
    local listen_addr="0.0.0.0"
    if [ "${HAS_IPV6:-false}" = "true" ] && [ "${BIND_V6_ONLY:-1}" = "0" ]; then
        listen_addr="::"
    fi

    local warp_outbound="" warp_rule=""
    if [ "${WARP_UNLOCK:-false}" = "true" ]; then
        warp_outbound=',
    {
      "protocol": "socks",
      "tag": "warp",
      "settings": {
        "address": "127.0.0.1",
        "port": 40000
      }
    }'
        warp_rule='
      {
        "type": "field",
        "domain": [
          "domain:instagram.com",
          "domain:cdninstagram.com",
          "domain:threads.net",
          "domain:facebook.com",
          "domain:fbcdn.net"
        ],
        "outboundTag": "warp"
      },'
    fi

    mkdir -p "$(dirname "$XRAY_CFG")"
    local tmp_xray
    tmp_xray="$(mktemp --suffix=.json "${XRAY_CFG}.tmp.XXXXXX")"

    cat << XRAY_EOF > "$tmp_xray"
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "listen": "${listen_addr}",
      "port": ${PORT},
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "${UUID}",
            "flow": "xtls-rprx-vision"
          }
        ],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "${SNI_DOMAIN}:443",
          "xver": 0,
          "serverNames": [
            "${SNI_DOMAIN}"
          ],
          "privateKey": "${PRIVATE_KEY}",
          "shortIds": [
            "${SHORT_ID}"
          ]
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": [
          "http",
          "tls",
          "quic"
        ],
        "domainsExcluded": [
          "challenges.cloudflare.com",
          "grok.com",
          "x.ai"
        ]
      }
    }
  ],
  "outbounds": [
    {
      "protocol": "freedom",
      "tag": "direct"
    },
    {
      "protocol": "blackhole",
      "tag": "block"
    }${warp_outbound}
  ],
  "routing": {
    "domainStrategy": "IPIfNonMatch",
    "rules": [
      {
        "type": "field",
        "domain": [
          "localhost",
          "full:metadata.google.internal",
          "full:metadata.tencentyun.com"
        ],
        "outboundTag": "block"
      },${warp_rule}
      {
        "type": "field",
        "ip": [
          "0.0.0.0/8",
          "10.0.0.0/8",
          "100.64.0.0/10",
          "127.0.0.0/8",
          "169.254.0.0/16",
          "172.16.0.0/12",
          "192.168.0.0/16",
          "::1/128",
          "fc00::/7",
          "fe80::/10"
        ],
        "outboundTag": "block"
      }
    ]
  }
}
XRAY_EOF

    chmod 644 "$tmp_xray"
    if ! jq empty "$tmp_xray" >/dev/null 2>&1; then
        rm -f "$tmp_xray"
        log_err "[错误] 生成的 Xray JSON 配置语法无效，已中止覆盖。"
        exit 1
    fi
    local xray_test_out=""
    if ! xray_test_out=$(/usr/local/bin/xray run -test -format=json -c "$tmp_xray" 2>&1); then
        rm -f "$tmp_xray"
        log_err "[错误] Xray 核心校验配置未通过 (xray run -test)，详细报错如下："
        echo "$xray_test_out" >&2
        exit 1
    fi
    mv -f "$tmp_xray" "$XRAY_CFG"
    if id -u xray >/dev/null 2>&1; then
        chown root:xray "$XRAY_CFG"
        chmod 640 "$XRAY_CFG"
    else
        chmod 644 "$XRAY_CFG"
    fi
}

render_hysteria_config() {
    mkdir -p "$(dirname "$HY2_CFG")"
    local tmp_hy2
    tmp_hy2="$(mktemp "${HY2_CFG}.tmp.XXXXXX")"

    local masq_domain="${SNI_DOMAIN}"

    if [ "${CERT_MODE:-selfsigned}" = "acme" ] && [ -n "${ACME_DOMAIN:-}" ]; then
        cat << HY2_ACME > "$tmp_hy2"
listen: :${PORT}

acme:
  domains:
    - ${ACME_DOMAIN}
  email: ${ACME_EMAIL:-admin@${ACME_DOMAIN}}
HY2_ACME
    else
        cat << HY2_TLS > "$tmp_hy2"
listen: :${PORT}

tls:
  cert: /etc/hysteria/server.crt
  key: /etc/hysteria/server.key
HY2_TLS
    fi

    if [ "$EDITION_TAG" = "CN_CLOUD" ]; then
        cat << 'HY2_CN_CC' >> "$tmp_hy2"

ignoreClientBandwidth: true

quic:
  maxIdleTimeout: 30s
  maxIncomingStreams: 1024
  disablePathMTUDiscovery: false
HY2_CN_CC
    else
        cat << 'HY2_OS_BW' >> "$tmp_hy2"

bandwidth:
  up: 1 gbps
  down: 1 gbps
HY2_OS_BW
        if [ "${TOTAL_RAM:-0}" -gt 1200 ]; then
            cat << 'HY2_OS_QUIC_BIG' >> "$tmp_hy2"

quic:
  initStreamReceiveWindow: 8388608
  maxStreamReceiveWindow: 16777216
  initConnReceiveWindow: 20971520
  maxConnReceiveWindow: 41943040
  maxIdleTimeout: 30s
  maxIncomingStreams: 1024
  disablePathMTUDiscovery: false
HY2_OS_QUIC_BIG
        else
            cat << 'HY2_OS_QUIC_SMALL' >> "$tmp_hy2"

quic:
  maxIdleTimeout: 30s
  maxIncomingStreams: 1024
  disablePathMTUDiscovery: false
HY2_OS_QUIC_SMALL
        fi
    fi

    cat << HY2_AUTH_MASQ >> "$tmp_hy2"

auth:
  type: password
  password: "${HY2_PASS}"

masquerade:
  type: proxy
  proxy:
    url: https://${masq_domain}/
    rewriteHost: true

outbounds:
  - name: direct
    type: direct
HY2_AUTH_MASQ

    if [ "${WARP_UNLOCK:-false}" = "true" ]; then
        cat << 'HY2_WARP_OUT' >> "$tmp_hy2"
  - name: warp
    type: socks5
    socks5:
      addr: 127.0.0.1:40000
HY2_WARP_OUT
    fi

    cat << 'HY2_ACL_SSRF' >> "$tmp_hy2"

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
HY2_ACL_SSRF

    if [ "${WARP_UNLOCK:-false}" = "true" ]; then
        cat << 'HY2_ACL_WARP' >> "$tmp_hy2"
    - warp(suffix:instagram.com)
    - warp(suffix:cdninstagram.com)
    - warp(suffix:threads.net)
    - warp(suffix:facebook.com)
    - warp(suffix:fbcdn.net)
HY2_ACL_WARP
    fi

    echo "    - direct(all)" >> "$tmp_hy2"

    chown hysteria:hysteria "$tmp_hy2" 2>/dev/null || true
    chmod 640 "$tmp_hy2"
    mv -f "$tmp_hy2" "$HY2_CFG"
}

save_env_file() {
    local tmp_env
    tmp_env="$(mktemp "${ENV_FILE}.tmp.XXXXXX")"
    cat << ENV_EOF > "$tmp_env"
VERSION="${VERSION}"
EDITION_TAG="${EDITION_TAG}"
PORT="${PORT}"
HOP_START="${HOP_START}"
HOP_END="${HOP_END}"
ENABLE_PORTHOP="${ENABLE_PORTHOP}"
SERVER_IP="${SERVER_IP}"
SERVER_IPV6="${SERVER_IPV6:-}"
CLASH_IPV6="${CLASH_IPV6:-false}"
UUID="${UUID}"
PRIVATE_KEY="${PRIVATE_KEY}"
PUBLIC_KEY="${PUBLIC_KEY}"
SHORT_ID="${SHORT_ID}"
SNI_DOMAIN="${SNI_DOMAIN}"
CLIENT_FP="${CLIENT_FP}"
HY2_PASS="${HY2_PASS}"
HY2_SNI="${HY2_SNI}"
CERT_MODE="${CERT_MODE:-selfsigned}"
ACME_DOMAIN="${ACME_DOMAIN:-}"
ACME_EMAIL="${ACME_EMAIL:-}"
HY2_CERT_SHA256="${HY2_CERT_SHA256:-}"
CLASH_SECRET="${CLASH_SECRET}"
CLIENT_UP_MBPS="${CLIENT_UP_MBPS:-50}"
CLIENT_DOWN_MBPS="${CLIENT_DOWN_MBPS:-300}"
WARP_UNLOCK="${WARP_UNLOCK:-false}"
ENV_EOF
    chmod 600 "$tmp_env"
    mv -f "$tmp_env" "$ENV_FILE"
}

apply_systemd_overrides() {
    local mem_limit_line="" limit_nofile="1048576" limit_nproc="512000"
    if [ "${TOTAL_RAM:-0}" -le 1200 ]; then
        mem_limit_line="Environment=GOMEMLIMIT=256MiB"
        limit_nofile="524288"
        limit_nproc="65536"
    elif [ "${TOTAL_RAM:-0}" -le 2400 ]; then
        mem_limit_line="Environment=GOMEMLIMIT=512MiB"
    fi

    mkdir -p /etc/systemd/system/xray.service.d /etc/systemd/system/hysteria-server.service.d
    cat << OVERRIDE_XRAY > /etc/systemd/system/xray.service.d/override.conf
[Service]
${mem_limit_line}
LimitNOFILE=${limit_nofile}
LimitNPROC=${limit_nproc}
Restart=always
RestartSec=3
OVERRIDE_XRAY

    cat << OVERRIDE_HY2 > /etc/systemd/system/hysteria-server.service.d/override.conf
[Service]
${mem_limit_line}
LimitNOFILE=${limit_nofile}
LimitNPROC=${limit_nproc}
Restart=always
RestartSec=3
OVERRIDE_HY2
}

install_porthop_script_and_service() {
    cat << 'HOP_APPLY_EOF' > "$PORTHOP_SCRIPT"
#!/usr/bin/env bash
set -euo pipefail

ENV_FILE="/etc/v2rayn_dualstack.env"
CHAIN="V2RAYN_PORTHOP"

clean_mode="false"
if [ "${1:-}" = "--clean" ]; then
    clean_mode="true"
fi

if [ -f "$ENV_FILE" ]; then
    # shellcheck disable=SC1090
    source "$ENV_FILE"
fi

HOP_START="${HOP_START:-20000}"
HOP_END="${HOP_END:-50000}"
PORT="${PORT:-}"
ENABLE_PORTHOP="${ENABLE_PORTHOP:-false}"

clean_nat_table() {
    local cmd="$1"
    command -v "$cmd" >/dev/null 2>&1 || return 0

    # Remove legacy v3.x direct PREROUTING REDIRECT rules for HOP_START:HOP_END
    local old_ports
    old_ports=$("$cmd" -t nat -S PREROUTING 2>/dev/null | awk -v r="${HOP_START}:${HOP_END}" '$0 ~ r && /-j REDIRECT/ {for (i=1;i<=NF;i++) if ($i=="--to-ports") print $(i+1)}' | sort -u || true)
    local p
    for p in $old_ports; do
        while "$cmd" -t nat -D PREROUTING -p udp --dport "${HOP_START}:${HOP_END}" -j REDIRECT --to-ports "$p" 2>/dev/null; do :; done
    done

    # Unlink and flush/delete dedicated chain cleanly
    while "$cmd" -t nat -D PREROUTING -p udp -j "$CHAIN" 2>/dev/null; do :; done
    "$cmd" -t nat -F "$CHAIN" 2>/dev/null || true
    "$cmd" -t nat -X "$CHAIN" 2>/dev/null || true
}

apply_nat_table() {
    local cmd="$1"
    command -v "$cmd" >/dev/null 2>&1 || return 0
    clean_nat_table "$cmd"

    if [ "$clean_mode" = "true" ] || [ "$ENABLE_PORTHOP" != "true" ] || [ -z "$PORT" ]; then
        return 0
    fi

    "$cmd" -t nat -N "$CHAIN"
    "$cmd" -t nat -A "$CHAIN" -p udp --dport "${HOP_START}:${HOP_END}" -j REDIRECT --to-ports "${PORT}"
    "$cmd" -t nat -I PREROUTING 1 -p udp -j "$CHAIN"
}

apply_nat_table iptables
apply_nat_table ip6tables
HOP_APPLY_EOF
    chmod +x "$PORTHOP_SCRIPT"

    if [ "${ENABLE_PORTHOP:-false}" = "true" ]; then
        cat << 'HOP_SVC_EOF' > "$PORTHOP_SERVICE"
[Unit]
Description=v2rayN UDP Port Hopping NAT Redirect Persistence
After=network-online.target ufw.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/v2rayn-porthop-apply
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
HOP_SVC_EOF
        systemctl daemon-reload
        systemctl enable v2rayn-porthop.service >/dev/null 2>&1 || true
        "$PORTHOP_SCRIPT"
    else
        systemctl disable v2rayn-porthop.service >/dev/null 2>&1 || true
        rm -f "$PORTHOP_SERVICE"
        systemctl daemon-reload
        "$PORTHOP_SCRIPT" --clean
    fi
}

collect_ssh_ports() {
    local raw_ports="" p
    if [ -n "${SSH_CONNECTION:-}" ]; then
        p=$(echo "$SSH_CONNECTION" | awk '{print $4}')
        raw_ports="${raw_ports} ${p}"
    fi
    p=$(ss -tlnp 2>/dev/null | awk '/sshd/{split($4,a,":"); print a[length(a)]}' || true)
    raw_ports="${raw_ports} ${p}"
    p=$(grep -hiE '^[[:space:]]*Port[[:space:]]+[0-9]+' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf 2>/dev/null | awk '{print $2}' || true)
    raw_ports="${raw_ports} ${p}"

    local valid_ports=""
    for p in $raw_ports; do
        if [[ "$p" =~ ^[0-9]+$ ]] && [ "$p" -ge 1 ] && [ "$p" -le 65535 ]; then
            valid_ports="${valid_ports}${p}"$'\n'
        fi
    done

    local unique_ports
    unique_ports=$(printf '%s' "$valid_ports" | sort -nu)
    if [ -z "$unique_ports" ]; then
        echo "22"
    else
        echo "$unique_ports"
    fi
}

clean_legacy_input_iptables() {
    local old_port="${1:-}"
    local cmd="iptables"
    for cmd in iptables ip6tables; do
        command -v "$cmd" >/dev/null 2>&1 || continue
        if [ -n "$old_port" ]; then
            while "$cmd" -D INPUT -p tcp --dport "$old_port" -j ACCEPT 2>/dev/null; do :; done
            while "$cmd" -D INPUT -p udp --dport "$old_port" -j ACCEPT 2>/dev/null; do :; done
        fi
        while "$cmd" -D INPUT -p tcp --dport "${PORT}" -j ACCEPT 2>/dev/null; do :; done
        while "$cmd" -D INPUT -p udp --dport "${PORT}" -j ACCEPT 2>/dev/null; do :; done
        while "$cmd" -D INPUT -p udp --dport "${HOP_START}:${HOP_END}" -j ACCEPT 2>/dev/null; do :; done
    done
}

apply_firewall_and_porthop() {
    local old_port="${1:-}"
    log_info "[6/7] 正在配置安全防火墙 (SSH 限速保护 + 节点端口放行 + 独立链端口跳跃)..."

    clean_legacy_input_iptables "$old_port"

    local ssh_ports ssh_p
    ssh_ports=$(collect_ssh_ports)

    if command -v ufw >/dev/null 2>&1; then
        # Clean previously tagged v2rayn rules in reverse index order
        local rule_nums num
        rule_nums=$(ufw status numbered 2>/dev/null | grep -E 'v2rayn-(port|porthop)' | sed -nE 's/^\[[[:space:]]*([0-9]+)\].*/\1/p' | sort -rn || true)
        for num in $rule_nums; do
            ufw --force delete "$num" >/dev/null 2>&1 || true
        done

        # Also clean untagged legacy port rules on migration/rotation
        if [ -n "$old_port" ] && [ "$old_port" != "$PORT" ]; then
            ufw --force delete allow "${old_port}/tcp" >/dev/null 2>&1 || true
            ufw --force delete allow "${old_port}/udp" >/dev/null 2>&1 || true
        fi
        ufw --force delete allow "${PORT}/tcp" >/dev/null 2>&1 || true
        ufw --force delete allow "${PORT}/udp" >/dev/null 2>&1 || true
        ufw --force delete allow "${HOP_START}:${HOP_END}/udp" >/dev/null 2>&1 || true

        if ! ufw status 2>/dev/null | grep -q "Status: active"; then
            ufw default deny incoming >/dev/null 2>&1 || true
            ufw default allow outgoing >/dev/null 2>&1 || true
        fi

        for ssh_p in $ssh_ports; do
            ufw limit "${ssh_p}/tcp" comment 'v2rayn-ssh' >/dev/null 2>&1 || ufw allow "${ssh_p}/tcp" >/dev/null 2>&1 || true
        done

        ufw allow "${PORT}/tcp" comment 'v2rayn-port' >/dev/null 2>&1 || true
        ufw allow "${PORT}/udp" comment 'v2rayn-port' >/dev/null 2>&1 || true
        if [ "${ENABLE_PORTHOP:-false}" = "true" ]; then
            ufw allow "${HOP_START}:${HOP_END}/udp" comment 'v2rayn-porthop' >/dev/null 2>&1 || true
        fi

        if ! ufw status 2>/dev/null | grep -q "Status: active"; then
            ufw --force enable >/dev/null 2>&1 || true
        fi
    else
        # Fallback dedicated filter chain when ufw is unavailable
        local cmd
        for cmd in iptables ip6tables; do
            command -v "$cmd" >/dev/null 2>&1 || continue
            while "$cmd" -D INPUT -j V2RAYN_INPUT 2>/dev/null; do :; done
            "$cmd" -F V2RAYN_INPUT 2>/dev/null || true
            "$cmd" -X V2RAYN_INPUT 2>/dev/null || true
            "$cmd" -N V2RAYN_INPUT
            "$cmd" -A V2RAYN_INPUT -p tcp --dport "${PORT}" -j ACCEPT
            "$cmd" -A V2RAYN_INPUT -p udp --dport "${PORT}" -j ACCEPT
            if [ "${ENABLE_PORTHOP:-false}" = "true" ]; then
                "$cmd" -A V2RAYN_INPUT -p udp --dport "${HOP_START}:${HOP_END}" -j ACCEPT
            fi
            "$cmd" -I INPUT 1 -j V2RAYN_INPUT
        done
    fi

    install_porthop_script_and_service
}

restart_and_verify_services() {
    log_info "[7/7] 正在启动并校验双栈服务健康状态..."
    systemctl daemon-reload
    systemctl enable xray hysteria-server >/dev/null 2>&1 || true

    if ! systemctl restart xray hysteria-server; then
        log_err "[错误] systemd 重启 xray 或 hysteria-server 失败！日志如下："
        journalctl -u xray -u hysteria-server -n 25 --no-pager >&2 || true
        exit 1
    fi

    local i=0 ready="false"
    while [ "$i" -lt 10 ]; do
        i=$((i + 1))
        if systemctl is-active --quiet xray && \
           systemctl is-active --quiet hysteria-server && \
           ss -tln 2>/dev/null | awk '{print $4}' | grep -qE ":${PORT}$" && \
           ss -uln 2>/dev/null | awk '{print $4}' | grep -qE ":${PORT}$"; then
            ready="true"
            break
        fi
        sleep 0.5
    done

    if [ "$ready" != "true" ]; then
        log_err "[错误] 服务未能按预期监听 ${PORT}/TCP 与 ${PORT}/UDP！排查日志如下："
        systemctl status xray hysteria-server --no-pager -l >&2 || true
        journalctl -u xray -u hysteria-server -n 25 --no-pager >&2 || true
        exit 1
    fi
    log_ok "   -> 双栈服务已健康启动并实测监听 ${PORT}/TCP (Xray) 与 ${PORT}/UDP (Hysteria 2)！"
}

write_links_file() {
    local vless_tag="VLESS-Reality-Global"
    local hy2_tag="Hysteria2-Brutal"
    if [ "$EDITION_TAG" = "CN_CLOUD" ]; then
        vless_tag="VLESS-Reality-CN"
        hy2_tag="Hysteria2-BBR-CN"
    fi

    local vless_link="vless://${UUID}@${SERVER_IP}:${PORT}?security=reality&encryption=none&pbk=${PUBLIC_KEY}&headerType=none&fp=${CLIENT_FP}&spx=%2F&type=tcp&flow=xtls-rprx-vision&sni=${SNI_DOMAIN}&sid=${SHORT_ID}#${vless_tag}"

    local hy2_query=""
    if [ "${CERT_MODE:-selfsigned}" = "acme" ]; then
        hy2_query="insecure=0&sni=${HY2_SNI}"
    elif [ -n "${HY2_CERT_SHA256:-}" ]; then
        hy2_query="insecure=1&pinSHA256=${HY2_CERT_SHA256}&sni=${HY2_SNI}"
    else
        hy2_query="insecure=1&sni=${HY2_SNI}"
    fi
    if [ "${ENABLE_PORTHOP:-false}" = "true" ]; then
        hy2_query="${hy2_query}&mport=${HOP_START}-${HOP_END}"
    fi
    local hy2_link="hy2://${HY2_PASS}@${SERVER_IP}:${PORT}?${hy2_query}#${hy2_tag}"

    local tmp_links
    tmp_links="$(mktemp "${LINKS_FILE}.tmp.XXXXXX")"

    cat << LINKS_EOF > "$tmp_links"
================================================================================
v2rayN ${VERSION} - ${EDITION}
服务器 IPv4 : ${SERVER_IP}
服务器 IPv6 : ${SERVER_IPV6:-未启用/无公网IPv6}
主监听端口  : ${PORT} (TCP: VLESS-Reality | UDP: Hysteria 2)
端口跳跃段  : $([ "${ENABLE_PORTHOP:-false}" = "true" ] && echo "${HOP_START}-${HOP_END} (已激活)" || echo "关闭 (国内云防QoS模式)")
伪装域名    : ${SNI_DOMAIN} (VLESS) | ${HY2_SNI} (Hy2)
证书安全    : $([ "${CERT_MODE:-selfsigned}" = "acme" ] && echo "ACME 权威CA校验" || echo "SHA-256 指纹固定 (${HY2_CERT_SHA256:-未生成})")
WARP 解锁   : $([ "${WARP_UNLOCK:-false}" = "true" ] && echo "已开启 (Meta/Instagram 双栈分流)" || echo "未开启 (纯净直连)")
Clash 控制  : 127.0.0.1:9097 (Secret: ${CLASH_SECRET:-})
Clash 配置  : ${CLASH_FILE} (输入 v2rayn clash 查看导出)
================================================================================

【节点链接 1: Hysteria 2】
${hy2_link}

【节点链接 2: VLESS-Reality】
${vless_link}

================================================================================
快捷管理命令:
  v2rayn             - 打开交互式管理菜单
  v2rayn doctor      - 运行全方位安全/网络/服务体检
  v2rayn clash       - 输出开箱即用的 Clash Verge YAML 完整配置
  v2rayn port        - 原子更换随机主端口 (自动刷新跳跃链/防火墙/Clash)
  v2rayn bandwidth   - 调整客户端 Brutal 宽带期望档位 (防小宽带过载)
  v2rayn sni         - 重测并切换低延迟 REALITY 伪装目标站
  v2rayn warp        - 管理 Instagram/Meta WARP 解锁 (on|off|status)
  v2rayn upgrade     - 一键在线升级脚本与 Xray / Hysteria 2 内核
================================================================================
LINKS_EOF

    chmod 600 "$tmp_links"
    mv -f "$tmp_links" "$LINKS_FILE"
}

render_all_configs() {
    local old_port="${1:-}"
    local force_cert_regen="${2:-false}"

    detect_runtime_resources
    set_edition_profile "${EDITION_TAG}"
    ensure_hy2_certificate "$force_cert_regen"
    render_xray_config
    render_hysteria_config
    save_env_file
    apply_systemd_overrides
    apply_firewall_and_porthop "$old_port"
    restart_and_verify_services
    render_clash_config "$CLASH_FILE"
    write_links_file
}

v2rayn_rotate_port() {
    if ! load_env_safe; then
        log_err "[错误] 未找到环境配置文件 ${ENV_FILE}！"
        exit 1
    fi
    set_edition_profile "$EDITION_TAG"
    local old_port="$PORT"
    local new_port
    new_port=$(generate_free_port "$old_port")
    log_warn "正在将主端口从 ${old_port} 原子切换为 ${new_port}..."
    PORT="$new_port"
    render_all_configs "$old_port" false
    log_ok "[成功] 主端口已安全切换为 ${new_port}，跳跃链、防火墙、Clash 与链接已同步更新！"
    cat "$LINKS_FILE"
}

v2rayn_set_bandwidth() {
    if ! load_env_safe; then
        log_err "[错误] 未找到环境配置文件 ${ENV_FILE}！"
        exit 1
    fi
    local up_val="${1:-}" down_val="${2:-}"
    if [ -z "$up_val" ] || [ -z "$down_val" ]; then
        echo -e "${SKYBLUE}当前客户端 Brutal 期望档位: 上行 ${CLIENT_UP_MBPS:-50} Mbps / 下行 ${CLIENT_DOWN_MBPS:-300} Mbps${PLAIN}"
        echo "请选择贴合您本地真实宽带的档位（建议设为真实宽带的 80%~90%，避免 Bufferbloat）："
        echo " 1. 温和宽带档 (Up: 30 Mbps / Down: 100 Mbps)"
        echo " 2. 主流百兆/三百兆档 (Up: 50 Mbps / Down: 300 Mbps) [默认推荐]"
        echo " 3. 千兆光纤档 (Up: 100 Mbps / Down: 800 Mbps)"
        echo " 4. 狂暴满血档 (Up: 100 Mbps / Down: 1000 Mbps)"
        echo " 5. 自定义数值"
        local bw_choice=""
        read -rp "请输入选项 [1-5]: " bw_choice
        case "$bw_choice" in
            1) up_val=30; down_val=100 ;;
            2) up_val=50; down_val=300 ;;
            3) up_val=100; down_val=800 ;;
            4) up_val=100; down_val=1000 ;;
            5)
                read -rp "请输入上行 Mbps (如 50): " up_val
                read -rp "请输入下行 Mbps (如 300): " down_val
                ;;
            *) log_err "无效选项"; return 1 ;;
        esac
    fi

    if ! [[ "$up_val" =~ ^[0-9]+$ ]] || ! [[ "$down_val" =~ ^[0-9]+$ ]] || [ "$up_val" -lt 5 ] || [ "$down_val" -lt 10 ]; then
        log_err "[错误] 带宽必须为合理正整数 (上行 >= 5, 下行 >= 10)。"
        return 1
    fi

    CLIENT_UP_MBPS="$up_val"
    CLIENT_DOWN_MBPS="$down_val"
    save_env_file
    render_clash_config "$CLASH_FILE"
    write_links_file
    log_ok "[成功] 客户端配置已更新为 Up: ${CLIENT_UP_MBPS} Mbps / Down: ${CLIENT_DOWN_MBPS} Mbps。请重新导入或复制 Clash 配置。"
}

v2rayn_set_sni() {
    if ! load_env_safe; then
        log_err "[错误] 未找到环境配置文件 ${ENV_FILE}！"
        exit 1
    fi
    set_edition_profile "$EDITION_TAG"
    local arg="${1:-auto}"
    if [ "$arg" = "auto" ]; then
        SNI_DOMAIN=$(select_best_reality_sni)
    else
        if [[ ! "$arg" =~ ^[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]]; then
            log_err "[错误] 域名格式不合法: $arg"
            return 1
        fi
        SNI_DOMAIN="$arg"
    fi
    if [ "${CERT_MODE:-selfsigned}" = "selfsigned" ]; then
        HY2_SNI="$SNI_DOMAIN"
        render_all_configs "" true
    else
        render_all_configs "" false
    fi
    log_ok "[成功] 伪装目标已更新为 ${SNI_DOMAIN}，服务与客户端配置已同步刷新！"
}

v2rayn_warp_control() {
    local action="${1:-status}"
    if ! load_env_safe; then
        log_err "[错误] 未找到环境配置文件 ${ENV_FILE}，请先运行主安装脚本。"
        exit 1
    fi
    set_edition_profile "$EDITION_TAG"

    case "$action" in
        status)
            echo "--- WARP 解锁状态 ---"
            echo "配置状态 (WARP_UNLOCK): ${WARP_UNLOCK:-false}"
            if systemctl is-active --quiet warp-svc 2>/dev/null; then
                echo "服务状态 (warp-svc)   : active"
                local trace
                trace=$(curl -fsS4m4 -x socks5h://127.0.0.1:40000 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null || true)
                echo "出口探测              : $(echo "$trace" | grep -E '^(warp|loc|colo)=' | tr '\n' ' ')"
            else
                echo "服务状态 (warp-svc)   : inactive / not installed"
            fi
            ;;
        off|disable)
            WARP_UNLOCK="false"
            if command -v warp-cli >/dev/null 2>&1; then
                warp-cli --accept-tos disconnect >/dev/null 2>&1 || true
            fi
            systemctl stop warp-svc 2>/dev/null || true
            systemctl disable warp-svc 2>/dev/null || true
            render_all_configs "" false
            log_ok "[成功] 已关闭 WARP 分流并恢复双栈纯净直连。"
            ;;
        on|enable)
            ensure_dependencies
            if ! command -v warp-cli >/dev/null 2>&1; then
                log_info "[1/3] 正在配置 Cloudflare WARP 官方源..."
                local arch codename
                arch=$(dpkg --print-architecture)
                # shellcheck disable=SC1091
                codename=$(source /etc/os-release 2>/dev/null && echo "${VERSION_CODENAME:-}")
                if [ -z "$codename" ]; then
                    log_err "[错误] 无法从 /etc/os-release 获取系统代号 (VERSION_CODENAME)。"
                    return 1
                fi
                mkdir -p /usr/share/keyrings /etc/apt/sources.list.d
                curl -fsSL https://pkg.cloudflareclient.com/pubkey.gpg | gpg --yes --dearmor --output /usr/share/keyrings/cloudflare-warp-archive-keyring.gpg
                echo "deb [arch=${arch} signed-by=/usr/share/keyrings/cloudflare-warp-archive-keyring.gpg] https://pkg.cloudflareclient.com/ ${codename} main" > /etc/apt/sources.list.d/cloudflare-client.list
                export DEBIAN_FRONTEND=noninteractive
                apt-get -o DPkg::Lock::Timeout=120 update -y >/dev/null
                apt-get -o DPkg::Lock::Timeout=120 install -y cloudflare-warp >/dev/null
            fi

            systemctl enable --now warp-svc >/dev/null 2>&1 || true
            sleep 1
            log_info "[2/3] 正在连接本地 Socks5 通道 (127.0.0.1:40000)..."
            warp-cli --accept-tos disconnect >/dev/null 2>&1 || true
            warp-cli --accept-tos registration new >/dev/null 2>&1 || warp-cli --accept-tos register >/dev/null 2>&1 || true
            warp-cli --accept-tos mode proxy >/dev/null 2>&1 || warp-cli --accept-tos set-mode proxy >/dev/null 2>&1 || true
            warp-cli --accept-tos proxy port 40000 >/dev/null 2>&1 || warp-cli --accept-tos set-proxy-port 40000 >/dev/null 2>&1 || true
            warp-cli --accept-tos connect >/dev/null 2>&1 || true

            local i=0 trace="" warp_ok="false"
            while [ "$i" -lt 8 ]; do
                i=$((i + 1))
                trace=$(curl -fsS4m4 -x socks5h://127.0.0.1:40000 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null || true)
                if echo "$trace" | grep -q "warp=on"; then
                    warp_ok="true"
                    break
                fi
                sleep 1
            done

            if [ "$warp_ok" != "true" ]; then
                log_err "[错误] WARP Socks5 (127.0.0.1:40000) 未就绪，已中止修改代理分流以防断网。"
                return 1
            fi

            local loc colo
            loc=$(echo "$trace" | awk -F= '/^loc=/{print $2}')
            colo=$(echo "$trace" | awk -F= '/^colo=/{print $2}')
            log_ok "   -> WARP 通道接通: ${loc:-未知} (${colo:-未知})"

            log_info "[3/3] 正在同步注入 Xray + Hysteria 2 双栈 Meta/Instagram 分流..."
            WARP_UNLOCK="true"
            render_all_configs "" false

            local ig_code
            ig_code=$(curl -fsSL --compressed -m 6 -x socks5h://127.0.0.1:40000 -A "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36" "https://www.instagram.com/" 2>/dev/null | grep -o '"country_code":"[^"]*"' | head -n1 || echo '"country_code":"未知"')
            log_ok "[成功] 双栈 WARP 分流已就绪！Instagram 识别结果: ${ig_code}"
            ;;
        *)
            log_err "用法: v2rayn warp [on|off|status]"
            return 1
            ;;
    esac
}

v2rayn_doctor() {
    load_env_safe || true
    echo -e "${SKYBLUE}==================== v2rayN 系统深度体检 (${VERSION}) ====================${PLAIN}"
    local ram_mb swap_mb disk_avail arch_val
    ram_mb=$(free -m | awk '/Mem:/{print $2}')
    swap_mb=$(free -m | awk '/Swap:/{print $2}')
    disk_avail=$(df -Ph / | awk 'NR==2{print $4}')
    arch_val=$(dpkg --print-architecture 2>/dev/null || uname -m)
    echo "系统信息 : $(source /etc/os-release 2>/dev/null && echo "${PRETTY_NAME:-Linux}") | ${arch_val} | 内核 $(uname -r)"
    echo "资源余量 : 物理内存 ${ram_mb}MB | Swap ${swap_mb}MB | 根分区可用 ${disk_avail}"

    echo -e "\n${SKYBLUE}[1] 内核网络与拥塞控制${PLAIN}"
    echo "拥塞算法 : $(cat /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null || echo 未知) | 队列: $(cat /proc/sys/net/core/default_qdisc 2>/dev/null || echo 未知)"
    echo "缓冲参数 : rmem_max=$(cat /proc/sys/net/core/rmem_max 2>/dev/null || echo -) | rmem_default=$(cat /proc/sys/net/core/rmem_default 2>/dev/null || echo -) | notsent_lowat=$(cat /proc/sys/net/ipv4/tcp_notsent_lowat 2>/dev/null || echo -)"

    echo -e "\n${SKYBLUE}[2] 核心服务与监听端口${PLAIN}"
    local xray_state hy2_state
    xray_state=$(systemctl is-active xray 2>/dev/null || echo inactive)
    hy2_state=$(systemctl is-active hysteria-server 2>/dev/null || echo inactive)
    echo "xray     : ${xray_state} ($(/usr/local/bin/xray version 2>/dev/null | awk 'NR==1{print $1, $2}' || echo 未安装))"
    echo "hysteria : ${hy2_state} ($(/usr/local/bin/hysteria version 2>/dev/null | awk '/Version:/{print $2; exit}' || echo 未安装))"
    if [ -n "${PORT:-}" ]; then
        local tcp_ok="未监听" udp_ok="未监听"
        ss -tln 2>/dev/null | awk '{print $4}' | grep -qE ":${PORT}$" && tcp_ok="正常监听"
        ss -uln 2>/dev/null | awk '{print $4}' | grep -qE ":${PORT}$" && udp_ok="正常监听"
        echo "端口实测 : ${PORT}/TCP -> ${tcp_ok} | ${PORT}/UDP -> ${udp_ok}"
    fi

    echo -e "\n${SKYBLUE}[3] 防火墙与端口跳跃${PLAIN}"
    if command -v ufw >/dev/null 2>&1; then
        ufw status 2>/dev/null | grep -E 'Status:|v2rayn-' || echo "UFW 无 v2rayn 标签规则"
    fi
    if [ "${ENABLE_PORTHOP:-false}" = "true" ]; then
        iptables -t nat -L V2RAYN_PORTHOP -n -v 2>/dev/null || echo "警告：未检测到 V2RAYN_PORTHOP NAT 链"
    else
        echo "端口跳跃 : 关闭 (模式 ${EDITION_TAG:-未知})"
    fi

    echo -e "\n${SKYBLUE}[4] TLS 证书与 REALITY 目标站检测${PLAIN}"
    if [ "${CERT_MODE:-selfsigned}" = "acme" ]; then
        echo "Hy2 证书 : ACME (${ACME_DOMAIN:-未知})"
    elif [ -f /etc/hysteria/server.crt ]; then
        local end_date sha_now
        end_date=$(openssl x509 -enddate -noout -in /etc/hysteria/server.crt 2>/dev/null | cut -d= -f2 || echo 未知)
        sha_now=$(openssl x509 -noout -fingerprint -sha256 -in /etc/hysteria/server.crt 2>/dev/null | awk -F= '{print $2}' | tr -d ': \r\n' | tr 'A-F' 'a-f' || echo 未知)
        echo "Hy2 证书 : 到期时间 ${end_date}"
        echo "SHA-256  : ${sha_now}"
    else
        echo "Hy2 证书 : 未找到 /etc/hysteria/server.crt"
    fi

    if [ -n "${SNI_DOMAIN:-}" ]; then
        local sni_probe
        sni_probe=$(curl -fsSI --tlsv1.3 --http2 --connect-timeout 3 --max-time 4 -o /dev/null -w 'HTTP/%{http_version} 握手 %{time_connect}s' "https://${SNI_DOMAIN}/" 2>/dev/null || echo "探测失败")
        echo "REALITY  : ${SNI_DOMAIN} -> ${sni_probe}"
    fi

    echo -e "\n${SKYBLUE}[5] WARP 与客户端校验${PLAIN}"
    echo "WARP 分流: ${WARP_UNLOCK:-false} | warp-svc: $(systemctl is-active warp-svc 2>/dev/null || echo inactive)"
    if [ -f "$CLASH_FILE" ]; then
        echo "Clash 配置: ${CLASH_FILE} (Controller Secret: ${CLASH_SECRET:-未设置})"
    fi
    echo -e "${SKYBLUE}==========================================================================${PLAIN}"
}

v2rayn_uninstall() {
    local auto_yes="${1:-}"
    if [ "$auto_yes" != "--yes" ] && [ "$auto_yes" != "-y" ]; then
        local confirm=""
        read -rp "确认完全卸载 v2rayN 双栈服务、防火墙代理规则及配置文件？(输入 yes 确认): " confirm
        if [ "$confirm" != "yes" ]; then
            echo "已取消卸载。"
            return 0
        fi
    fi

    log_warn "正在停止并清理 v2rayN 双栈组件..."
    systemctl stop xray hysteria-server v2rayn-porthop.service 2>/dev/null || true
    systemctl disable xray hysteria-server v2rayn-porthop.service 2>/dev/null || true

    if [ -x "$PORTHOP_SCRIPT" ]; then
        "$PORTHOP_SCRIPT" --clean 2>/dev/null || true
    fi

    if command -v ufw >/dev/null 2>&1; then
        local rule_nums num
        rule_nums=$(ufw status numbered 2>/dev/null | grep -E 'v2rayn-(port|porthop)' | sed -nE 's/^\[[[:space:]]*([0-9]+)\].*/\1/p' | sort -rn || true)
        for num in $rule_nums; do
            ufw --force delete "$num" >/dev/null 2>&1 || true
        done
    fi

    if load_env_safe; then
        if command -v ufw >/dev/null 2>&1 && [ -n "${PORT:-}" ]; then
            ufw --force delete allow "${PORT}/tcp" >/dev/null 2>&1 || true
            ufw --force delete allow "${PORT}/udp" >/dev/null 2>&1 || true
            ufw --force delete allow "${HOP_START:-20000}:${HOP_END:-50000}/udp" >/dev/null 2>&1 || true
        fi
        clean_legacy_input_iptables "${PORT:-}"
    fi

    rm -f "$PORTHOP_SCRIPT" "$PORTHOP_SERVICE" "$SYSCTL_FILE" "$RESOLVED_CONF" \
          /etc/sysctl.d/99-cn-cloud-optimize.conf /etc/sysctl.d/99-overseas-giga-optimize.conf \
          /etc/systemd/system/xray.service.d/override.conf /etc/systemd/system/hysteria-server.service.d/override.conf \
          /etc/systemd/system/xray.service /etc/systemd/system/hysteria-server.service \
          /etc/systemd/system/hysteria-server@.service \
          /usr/local/bin/xray /usr/local/bin/hysteria /usr/local/bin/v2rayn \
          "$ENV_FILE" "$LINKS_FILE" "$CLASH_FILE" 2>/dev/null || true
    rm -rf /usr/local/etc/xray /etc/hysteria "$LIB_INSTALL_DIR" \
           /etc/systemd/system/xray.service.d /etc/systemd/system/hysteria-server.service.d 2>/dev/null || true

    chattr -i /etc/resolv.conf 2>/dev/null || true
    systemctl daemon-reload
    sysctl --system >/dev/null 2>&1 || true
    log_ok "[完成] v2rayN 双栈代理组件及网络规则已彻底卸载（SSH 防火墙规则已保留）。"
}

install_cli_and_libs() {
    local src_lib_dir="${V2RAYN_LIB_DIR:-$LIB_INSTALL_DIR}"
    mkdir -p "$LIB_INSTALL_DIR"
    if [ "$src_lib_dir" != "$LIB_INSTALL_DIR" ]; then
        cp -f "${src_lib_dir}/common.sh" "${LIB_INSTALL_DIR}/common.sh"
        cp -f "${src_lib_dir}/clash-template.sh" "${LIB_INSTALL_DIR}/clash-template.sh"
    fi
    chmod 755 "$LIB_INSTALL_DIR"
    chmod 644 "${LIB_INSTALL_DIR}/common.sh" "${LIB_INSTALL_DIR}/clash-template.sh"

    local cli_tmp
    cli_tmp="$(mktemp /usr/local/bin/v2rayn.tmp.XXXXXX)"
    cat << 'CLI_EOF' > "$cli_tmp"
#!/usr/bin/env bash
set -euo pipefail

LIB_DIR="/usr/local/lib/v2rayn"
if [ ! -f "${LIB_DIR}/common.sh" ] || [ ! -f "${LIB_DIR}/clash-template.sh" ]; then
    echo "[错误] 缺少核心库 ${LIB_DIR}，请重新运行安装脚本。" >&2
    exit 1
fi

# shellcheck disable=SC1091
source "${LIB_DIR}/common.sh"
# shellcheck disable=SC1091
source "${LIB_DIR}/clash-template.sh"

show_menu() {
    clear
    cat << 'BANNER'
  _    _ ___  _ __ __ _ _   _ _ __  
 | |  | |_  )| '__/ _` | | | | '_ \ 
 | |/\| |/ / | | | (_| | |_| | | | |
  \_/\_/ /___|_|  \__,_|\__, |_| |_|  (v4.0 安全·稳定·急速旗舰版)
                        |___/       
BANNER
    echo -e "\033[0;36m=== v2rayN 双栈智能运维控制台 ===\033[0m"
    echo " 1. 查看节点链接与配置摘要"
    echo " 2. 导出 Clash Verge YAML 配置"
    echo " 3. 原子更换随机主端口"
    echo " 4. 调整客户端 Brutal 宽带期望档位"
    echo " 5. 重测并切换 REALITY 伪装目标站"
    echo " 6. 轮换 Hysteria 2 证书并刷新指纹"
    echo " 7. 管理 WARP Instagram/Meta 解锁"
    echo " 8. 运行全方位深度体检 (doctor)"
    echo " 9. 重启双栈服务 (Xray + Hysteria 2)"
    echo "10. 在线热更新脚本与双核"
    echo "11. 彻底卸载"
    echo " 0. 退出"
    echo "------------------------------------------------"
    local choice=""
    read -rp "请输入选项 [0-11]: " choice
    case "$choice" in
        1) cat "$LINKS_FILE" ;;
        2) cat "$CLASH_FILE" ;;
        3) v2rayn_rotate_port ;;
        4) v2rayn_set_bandwidth ;;
        5) v2rayn_set_sni auto ;;
        6)
            load_env_safe || { log_err "[错误] 未找到环境配置文件 ${ENV_FILE}"; exit 1; }
            set_edition_profile "$EDITION_TAG"
            render_all_configs "" true
            log_ok "[成功] 证书已轮换并同步刷新客户端指纹与配置！"
            ;;
        7)
            local w_act=""
            read -rp "请输入操作 (on / off / status): " w_act
            v2rayn_warp_control "${w_act:-status}"
            ;;
        8) v2rayn_doctor ;;
        9)
            load_env_safe || true
            restart_and_verify_services
            ;;
        10)
            ensure_work_tmp
            curl -fsSL "${REPO_BASE}/install.sh" -o "${WORK_TMP}/install.sh"
            bash -n "${WORK_TMP}/install.sh"
            bash "${WORK_TMP}/install.sh" update
            cleanup_work_tmp
            ;;
        11) v2rayn_uninstall ;;
        0) exit 0 ;;
        *) echo "无效选项" ;;
    esac
}

case "${1:-}" in
    links) cat "$LINKS_FILE" ;;
    clash) cat "$CLASH_FILE" ;;
    port) v2rayn_rotate_port ;;
    bandwidth|bw) shift; v2rayn_set_bandwidth "$@" ;;
    sni) shift; v2rayn_set_sni "${1:-auto}" ;;
    cert)
        load_env_safe || { log_err "[错误] 未找到环境配置文件 ${ENV_FILE}"; exit 1; }
        set_edition_profile "$EDITION_TAG"
        render_all_configs "" true
        log_ok "[成功] 证书已轮换！"
        ;;
    warp) shift; v2rayn_warp_control "${1:-status}" ;;
    doctor) v2rayn_doctor ;;
    status)
        systemctl status xray hysteria-server --no-pager -l
        ;;
    restart)
        load_env_safe || { log_err "[错误] 未找到环境配置文件 ${ENV_FILE}"; exit 1; }
        restart_and_verify_services
        ;;
    upgrade|update)
        shift
        ensure_work_tmp
        trap cleanup_work_tmp EXIT
        curl -fsSL "${REPO_BASE}/install.sh" -o "${WORK_TMP}/install.sh"
        bash -n "${WORK_TMP}/install.sh"
        bash "${WORK_TMP}/install.sh" update "$@"
        ;;
    uninstall)
        shift
        v2rayn_uninstall "${1:-}"
        ;;
    *) show_menu ;;
esac
CLI_EOF

    chmod +x "$cli_tmp"
    mv -f "$cli_tmp" /usr/local/bin/v2rayn
}

v2rayn_main() {
    local target_edition="$1"
    shift || true

    local core_action="upgrade"
    local override_sni="" override_domain="" override_email=""
    local override_up="" override_down="" override_ipv6=""
    local force_cert_regen="false"

    while [ "$#" -gt 0 ]; do
        case "$1" in
            --cn|-cn|--overseas|--global|-g|-o|update|--update|-u)
                ;;
            --config-only)
                core_action="config-only"
                ;;
            --ref)
                shift
                [ "$#" -gt 0 ] || { log_err "[错误] --ref 需要参数"; exit 1; }
                REPO_REF="$1"
                REPO_BASE="https://raw.githubusercontent.com/${REPO_OWNER}/${REPO_NAME}/${REPO_REF}"
                ;;
            --sni)
                shift
                [ "$#" -gt 0 ] || { log_err "[错误] --sni 需要参数"; exit 1; }
                override_sni="$1"
                ;;
            --domain)
                shift
                [ "$#" -gt 0 ] || { log_err "[错误] --domain 需要参数"; exit 1; }
                override_domain="$1"
                ;;
            --email)
                shift
                [ "$#" -gt 0 ] || { log_err "[错误] --email 需要参数"; exit 1; }
                override_email="$1"
                ;;
            --up)
                shift
                [ "$#" -gt 0 ] || { log_err "[错误] --up 需要参数"; exit 1; }
                override_up="$1"
                ;;
            --down)
                shift
                [ "$#" -gt 0 ] || { log_err "[错误] --down 需要参数"; exit 1; }
                override_down="$1"
                ;;
            --ipv6)
                override_ipv6="true"
                ;;
            --no-ipv6)
                override_ipv6="false"
                ;;
            --regen-cert)
                force_cert_regen="true"
                ;;
        esac
        shift || true
    done

    trap cleanup_work_tmp EXIT
    require_root
    check_system_compat
    ensure_dependencies
    detect_cloud_environment
    set_edition_profile "$target_edition"
    detect_public_ip

    MIGRATED_OLD_PORT=""
    local mode="fresh"
    if extract_existing_config; then
        mode="update"
        log_ok ">> 锁定已有配置 -> 端口: ${PORT} | 伪装站: ${SNI_DOMAIN} | 模式: ${EDITION_TAG}"
    fi

    if [ -n "$override_sni" ]; then
        SNI_DOMAIN="$override_sni"
        if [ "$mode" = "update" ] && [ "${CERT_MODE:-selfsigned}" = "selfsigned" ]; then
            HY2_SNI="$SNI_DOMAIN"
            force_cert_regen="true"
        fi
    fi
    [ -n "$override_domain" ] && { CERT_MODE="acme"; ACME_DOMAIN="$override_domain"; }
    [ -n "$override_email" ] && ACME_EMAIL="$override_email"
    [ -n "$override_up" ] && CLIENT_UP_MBPS="$override_up"
    [ -n "$override_down" ] && CLIENT_DOWN_MBPS="$override_down"
    [ -n "$override_ipv6" ] && CLASH_IPV6="$override_ipv6"

    if [ "$EDITION_TAG" = "CN_CLOUD" ]; then
        clean_cn_cloud_monitors
    else
        log_info "[1/7] 海外纯净环境校验完成 (${DETECTED_VENDOR})..."
    fi
    configure_journald_and_swap
    configure_dns_safely
    apply_kernel_sysctl
    install_or_upgrade_cores "$core_action"

    if [ "$mode" = "fresh" ]; then
        PORT=$(generate_free_port)
        UUID=$(cat /proc/sys/kernel/random/uuid)
        SNI_DOMAIN="${override_sni:-$(select_best_reality_sni)}"
        HY2_SNI="${SNI_DOMAIN}"
        SHORT_ID=$(openssl rand -hex 5)
        HY2_PASS=$(openssl rand -base64 24 | tr -dc 'a-zA-Z0-9' | head -c 24)
        CLASH_SECRET=$(openssl rand -hex 16)
        CLIENT_UP_MBPS="${CLIENT_UP_MBPS:-50}"
        CLIENT_DOWN_MBPS="${CLIENT_DOWN_MBPS:-300}"
        CERT_MODE="${CERT_MODE:-selfsigned}"
        WARP_UNLOCK="${WARP_UNLOCK:-false}"
        CLASH_IPV6="${CLASH_IPV6:-false}"

        local keypair
        keypair=$(/usr/local/bin/xray x25519)
        PRIVATE_KEY=$(echo "$keypair" | awk -F':' '/Private/{print $2}' | tr -d ' \r\n')
        PUBLIC_KEY=$(echo "$keypair" | awk -F':' '/Public|Password/{print $2}' | tr -d ' \r\n')
        if [ -z "$PRIVATE_KEY" ] || [ -z "$PUBLIC_KEY" ]; then
            log_err "[错误] 生成 REALITY X25519 密钥对失败。"
            exit 1
        fi
    fi

    render_all_configs "$MIGRATED_OLD_PORT" "$force_cert_regen"
    install_cli_and_libs

    clear
    cat "$LINKS_FILE"
}
