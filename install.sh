#!/usr/bin/env bash
# ==============================================================================
# v2rayN v4.0 (安全·稳定·急速 多厂商智能自适应旗舰版)
# Multi-Cloud Intelligent Adaptive Dual-Stack (VLESS-Reality + Hysteria 2)
# Repository: https://github.com/zyjshb/v2rayN
# ==============================================================================
set -euo pipefail
trap '' HUP

REPO_OWNER="zyjshb"
REPO_NAME="v2rayN"
REPO_REF="${V2RAYN_REF:-main}"
ENV_FILE="/etc/v2rayn_dualstack.env"

BOOT_TMP=""
cleanup_boot_tmp() {
    if [ -n "${BOOT_TMP:-}" ] && [ -d "${BOOT_TMP:-}" ]; then
        rm -rf "${BOOT_TMP}"
    fi
}
trap cleanup_boot_tmp EXIT

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    echo -e "\033[0;31m[错误] 此脚本必须以 root 用户运行！\033[0m" >&2
    exit 1
fi

# Pre-parse --ref so library loading honors pinned tag/commit
prev_arg=""
for arg in "$@"; do
    if [ "$prev_arg" = "--ref" ]; then
        REPO_REF="$arg"
        prev_arg=""
        continue
    fi
    if [ "$arg" = "--ref" ]; then
        prev_arg="--ref"
    fi
done
REPO_BASE="https://raw.githubusercontent.com/${REPO_OWNER}/${REPO_NAME}/${REPO_REF}"

bootstrap_libs() {
    local script_dir=""
    script_dir=$(dirname "$(readlink -f "$0" 2>/dev/null || echo "$0")" 2>/dev/null || pwd)

    if [ -f "${script_dir}/lib/common.sh" ] && [ -f "${script_dir}/lib/clash-template.sh" ]; then
        V2RAYN_LIB_DIR="${script_dir}/lib"
    else
        if ! command -v curl >/dev/null 2>&1; then
            echo -e "\033[0;31m[错误] 缺少 curl，请先安装 curl 后重试。\033[0m" >&2
            exit 1
        fi
        BOOT_TMP="$(mktemp -d /tmp/v2rayn-boot.XXXXXX)"
        mkdir -p "${BOOT_TMP}/lib"
        echo -e "\033[0;36m>> 正在从 GitHub (${REPO_REF}) 加载 v4.0 核心组件...\033[0m"
        curl -fsSL "${REPO_BASE}/lib/common.sh" -o "${BOOT_TMP}/lib/common.sh"
        curl -fsSL "${REPO_BASE}/lib/clash-template.sh" -o "${BOOT_TMP}/lib/clash-template.sh"
        if [ ! -s "${BOOT_TMP}/lib/common.sh" ] || [ ! -s "${BOOT_TMP}/lib/clash-template.sh" ]; then
            echo -e "\033[0;31m[错误] 核心组件下载为空，请检查网络或 --ref 参数。\033[0m" >&2
            exit 1
        fi
        bash -n "${BOOT_TMP}/lib/common.sh"
        bash -n "${BOOT_TMP}/lib/clash-template.sh"
        V2RAYN_LIB_DIR="${BOOT_TMP}/lib"
    fi

    # shellcheck disable=SC1091
    source "${V2RAYN_LIB_DIR}/common.sh"
    # shellcheck disable=SC1091
    source "${V2RAYN_LIB_DIR}/clash-template.sh"
    export V2RAYN_LIB_DIR
    export V2RAYN_REF="$REPO_REF"
}

print_banner() {
    clear
    cat << 'BANNER'
  _    _ ___  _ __ __ _ _   _ _ __  
 | |  | |_  )| '__/ _` | | | | '_ \ 
 | |/\| |/ / | | | (_| | |_| | | | |
  \_/\_/ /___|_|  \__,_|\__, |_| |_|  (v4.0 安全·稳定·急速 多厂商自适应版)
                        |___/       
BANNER
    echo -e "${SKYBLUE}================================================================${PLAIN}"
    echo -e "${GREEN}【AI 智能环境深度侦测结果】${PLAIN}"
    echo -e " 宿主机识别 : ${PURPLE}${DETECTED_VENDOR}${PLAIN}"
    echo -e " 物理内存   : ${YELLOW}${TOTAL_RAM} MB${PLAIN} | 架构: ${CPU_ARCH} | IPv6: ${HAS_IPV6}"
    echo -e " 研判特征   : ${REASON}"
    if [ "$IS_CN_CLOUD" = "true" ]; then
        echo -e " 智能推荐   : ${GREEN}[选项 1] 国内主流云特调版 (平滑QUIC-BBR · 切除流氓监控 · 防1Mbps锁速)${PLAIN}"
    else
        echo -e " 智能推荐   : ${GREEN}[选项 2] 海外主流 VPS 特调版 (Brutal · 独立链端口跳跃 · 跨洋高BDP)${PLAIN}"
    fi
    echo -e "${SKYBLUE}================================================================${PLAIN}"
}

main() {
    bootstrap_libs
    check_system_compat

    local force_mode="" is_auto_update="false" direct_cmd=""
    for arg in "$@"; do
        case "$arg" in
            --cn|-cn) force_mode="cn" ;;
            --overseas|--global|-g|-o) force_mode="overseas" ;;
            update|--update|-u) is_auto_update="true" ;;
            doctor) direct_cmd="doctor" ;;
            uninstall) direct_cmd="uninstall" ;;
        esac
    done

    if [ "$direct_cmd" = "doctor" ]; then
        v2rayn_doctor
        exit 0
    elif [ "$direct_cmd" = "uninstall" ]; then
        local auto_yes=""
        for arg in "$@"; do
            if [ "$arg" = "--yes" ] || [ "$arg" = "-y" ]; then
                auto_yes="--yes"
            fi
        done
        v2rayn_uninstall "$auto_yes"
        exit 0
    fi

    if [ -n "$force_mode" ]; then
        v2rayn_main "$force_mode" "$@"
        exit 0
    fi

    detect_cloud_environment

    if [ -f "$ENV_FILE" ]; then
        # shellcheck disable=SC1090
        source "$ENV_FILE"
        if [ "$is_auto_update" = "true" ]; then
            if [ "${EDITION_TAG:-}" = "CN_CLOUD" ]; then
                echo -e "${GREEN}>> 检测到已安装 [国内主流云特调版]，正在执行 v4.0 无缝热升级...${PLAIN}"
                v2rayn_main "cn" "$@"
                exit 0
            else
                echo -e "${GREEN}>> 检测到已安装 [海外主流 VPS 特调版]，正在执行 v4.0 无缝热升级...${PLAIN}"
                v2rayn_main "overseas" "$@"
                exit 0
            fi
        fi
    elif [ "$is_auto_update" = "true" ]; then
        if [ "$IS_CN_CLOUD" = "true" ]; then
            v2rayn_main "cn" "$@"
        else
            v2rayn_main "overseas" "$@"
        fi
        exit 0
    fi

    print_banner

    if [ -n "${EDITION_TAG:-}" ]; then
        echo -e " 当前已安装 : ${YELLOW}${EDITION_TAG}${PLAIN} (升级/切换模式将自动保留端口、密钥与 WARP 状态)"
        echo "----------------------------------------------------------------"
    fi

    echo "请选择想要应用的调优方案:"
    echo -e " ${GREEN}1.${PLAIN} 国内主流云特调版 (${YELLOW}阿里云/腾讯云/华为云/百度云${PLAIN} - 切除云监控 + 内存防爆 + 防QoS锁速)"
    echo -e " ${GREEN}2.${PLAIN} 海外主流 VPS 特调版 (${YELLOW}RackNerd/DMIT/搬瓦工/Claw/Akile/Vultr${PLAIN} - Brutal + 端口跳跃)"
    echo -e " ${GREEN}3.${PLAIN} 退出"
    echo "----------------------------------------------------------------"

    local default_choice="1"
    if [ "${EDITION_TAG:-}" = "OVERSEAS_GIGA" ]; then
        default_choice="2"
    elif [ "${EDITION_TAG:-}" = "CN_CLOUD" ]; then
        default_choice="1"
    elif [ "$IS_CN_CLOUD" = "false" ]; then
        default_choice="2"
    fi

    local user_choice=""
    if [ -t 0 ]; then
        read -rp "请输入选项 [默认回车使用推荐选项 $default_choice]: " user_choice
    elif [ -e /dev/tty ]; then
        read -rp "请输入选项 [默认回车使用推荐选项 $default_choice]: " user_choice < /dev/tty || true
    fi
    user_choice="${user_choice:-$default_choice}"

    case "$user_choice" in
        1) v2rayn_main "cn" "$@" ;;
        2) v2rayn_main "overseas" "$@" ;;
        3) echo "已取消安装。"; exit 0 ;;
        *)
            echo -e "${YELLOW}输入无效，自动使用智能推荐方案 (${default_choice})...${PLAIN}"
            v2rayn_main "$default_choice" "$@"
            ;;
    esac
}

main "$@"
