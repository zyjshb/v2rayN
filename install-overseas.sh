#!/usr/bin/env bash
# ==============================================================================
# v2rayN v4.0 - 海外主流 VPS 厂商特调版入口 (RackNerd / DMIT / 搬瓦工 / Claw / Vultr)
# Specialized Flagship Edition for Overseas VPS Providers
# Repository: https://github.com/zyjshb/v2rayN
# ==============================================================================
set -euo pipefail
trap '' HUP

REPO_OWNER="zyjshb"
REPO_NAME="v2rayN"
REPO_REF="${V2RAYN_REF:-main}"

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

script_dir=$(dirname "$(readlink -f "$0" 2>/dev/null || echo "$0")" 2>/dev/null || pwd)
if [ -f "${script_dir}/lib/common.sh" ] && [ -f "${script_dir}/lib/clash-template.sh" ]; then
    V2RAYN_LIB_DIR="${script_dir}/lib"
else
    BOOT_TMP="$(mktemp -d /tmp/v2rayn-os.XXXXXX)"
    mkdir -p "${BOOT_TMP}/lib"
    curl -fsSL "${REPO_BASE}/lib/common.sh" -o "${BOOT_TMP}/lib/common.sh"
    curl -fsSL "${REPO_BASE}/lib/clash-template.sh" -o "${BOOT_TMP}/lib/clash-template.sh"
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

v2rayn_main "overseas" "$@"
