#!/usr/bin/env bash
# Phase 4 clean idempotent teardown (`otter uninstall`).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OTTER_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# shellcheck source=../lib/common.sh
source "${OTTER_ROOT}/lib/common.sh"

YES=0
DRY_RUN=0
REMOVE_BINARIES=0
REMOVE_CODE_SERVER=0
SKIP_SYSTEMCTL=0
RUN_USER="${SUDO_USER:-$(id -un)}"
ENV_FILE="${OTTER_ENV_FILE:-/etc/otter.env}"
SYSTEMD_DIR="${OTTER_SYSTEMD_DIR:-/etc/systemd/system}"
BIN_DIR="/usr/local/bin"
CF_DIR=""
CS_CONFIG=""

usage() {
    cat <<'EOF'
Usage: otter uninstall [options]

Stop and disable Otter systemd services and remove unit files, /etc/otter.env,
and rendered configs cleanly and idempotently.

Options:
  -y, --yes               Skip confirmation prompt
  --remove-binaries       Also remove ttyd and cloudflared from --bin-dir
  --remove-code-server    Also remove code-server config (and binary if in --bin-dir or /usr/bin)
  --run-user <os_user>    OS user owning ~/.cloudflared and ~/.config/code-server
  --env-file <path>       Path to otter.env (default: /etc/otter.env)
  --systemd-dir <dir>     Path to systemd units (default: /etc/systemd/system)
  --cf-dir <dir>          Path to .cloudflared directory
  --cs-config <path>      Path to code-server config.yaml
  --bin-dir <dir>         Directory containing ttyd/cloudflared (default: /usr/local/bin)
  --skip-systemctl        Skip systemctl stop/disable/daemon-reload calls
  --dry-run               Preview actions without deleting anything
  -h, --help              Show this help message
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -y | --yes)
                YES=1
                shift
                ;;
            --remove-binaries)
                REMOVE_BINARIES=1
                shift
                ;;
            --remove-code-server)
                REMOVE_CODE_SERVER=1
                shift
                ;;
            --run-user)
                [[ $# -ge 2 ]] || die "--run-user requires a value"
                RUN_USER="$2"
                shift 2
                ;;
            --env-file)
                [[ $# -ge 2 ]] || die "--env-file requires a path"
                ENV_FILE="$2"
                shift 2
                ;;
            --systemd-dir)
                [[ $# -ge 2 ]] || die "--systemd-dir requires a directory"
                SYSTEMD_DIR="$2"
                shift 2
                ;;
            --cf-dir)
                [[ $# -ge 2 ]] || die "--cf-dir requires a directory"
                CF_DIR="$2"
                shift 2
                ;;
            --cs-config)
                [[ $# -ge 2 ]] || die "--cs-config requires a path"
                CS_CONFIG="$2"
                shift 2
                ;;
            --bin-dir)
                [[ $# -ge 2 ]] || die "--bin-dir requires a directory"
                BIN_DIR="$2"
                shift 2
                ;;
            --skip-systemctl)
                SKIP_SYSTEMCTL=1
                shift
                ;;
            --dry-run)
                DRY_RUN=1
                shift
                ;;
            -h | --help)
                usage
                exit 0
                ;;
            *)
                die "Unknown option for 'otter uninstall': $1"
                ;;
        esac
    done
}

remove_path() {
    local target="$1"
    if [[ ! -e "$target" && ! -L "$target" ]]; then
        return 0
    fi
    if [[ "$DRY_RUN" -eq 1 ]]; then
        log_info "[dry-run] Would remove ${target}"
        return 0
    fi
    if [[ -w "$(dirname "$target")" && "$target" != /etc/* && "$target" != /usr/* ]]; then
        rm -f "$target"
    else
        otter_run_privileged rm -f "$target"
    fi
    log_ok "Removed ${target}"
}

teardown_systemd() {
    local units=(otter-tunnel.service otter-code-server.service otter-ttyd.service)
    local unit any_unit=0

    if [[ "$SKIP_SYSTEMCTL" -eq 0 ]] && command -v systemctl >/dev/null 2>&1; then
        for unit in "${units[@]}"; do
            if systemctl is-active --quiet "$unit" 2>/dev/null || systemctl is-enabled --quiet "$unit" 2>/dev/null; then
                any_unit=1
                if [[ "$DRY_RUN" -eq 1 ]]; then
                    log_info "[dry-run] Would disable and stop ${unit}"
                else
                    otter_run_privileged systemctl disable --now "$unit" >/dev/null 2>&1 || true
                    log_ok "Stopped and disabled ${unit}"
                fi
            fi
        done
    fi

    for unit in "${units[@]}"; do
        if [[ -e "${SYSTEMD_DIR}/${unit}" || -L "${SYSTEMD_DIR}/${unit}" ]]; then
            any_unit=1
            remove_path "${SYSTEMD_DIR}/${unit}"
        fi
    done

    if [[ "$any_unit" -eq 1 && "$SKIP_SYSTEMCTL" -eq 0 && "$DRY_RUN" -eq 0 ]] && command -v systemctl >/dev/null 2>&1; then
        otter_run_privileged systemctl daemon-reload >/dev/null 2>&1 || true
    fi
}

main() {
    parse_args "$@"

    if [[ -z "$CF_DIR" || -z "$CS_CONFIG" ]]; then
        if otter_resolve_user_info "$RUN_USER" 2>/dev/null; then
            [[ -n "$CF_DIR" ]] || CF_DIR="${OTTER_TARGET_HOME}/.cloudflared"
            [[ -n "$CS_CONFIG" ]] || CS_CONFIG="${OTTER_TARGET_HOME}/.config/code-server/config.yaml"
        else
            [[ -n "$CF_DIR" ]] || CF_DIR="${HOME}/.cloudflared"
            [[ -n "$CS_CONFIG" ]] || CS_CONFIG="${HOME}/.config/code-server/config.yaml"
        fi
    fi

    if [[ "$YES" -eq 0 && "$DRY_RUN" -eq 0 ]]; then
        local reply=""
        read -rp "Uninstall Otter services and configs? [y/N]: " reply
        case "$reply" in
            y | Y | yes | YES) ;;
            *)
                log_info "Uninstall cancelled."
                return 0
                ;;
        esac
    fi

    teardown_systemd
    remove_path "$ENV_FILE"
    remove_path "/etc/otter-tmux.conf"
    remove_path "${CF_DIR}/config.yml"

    if [[ "$REMOVE_CODE_SERVER" -eq 1 ]]; then
        remove_path "$CS_CONFIG"
        if [[ -e "${BIN_DIR}/code-server" ]]; then
            remove_path "${BIN_DIR}/code-server"
        elif command -v code-server >/dev/null 2>&1; then
            remove_path "$(command -v code-server)"
        fi
    fi

    if [[ "$REMOVE_BINARIES" -eq 1 ]]; then
        remove_path "${BIN_DIR}/ttyd"
        remove_path "${BIN_DIR}/cloudflared"
    fi

    if [[ "$DRY_RUN" -eq 1 ]]; then
        log_ok "[dry-run] Uninstall preview complete."
    else
        log_ok "Otter uninstall complete."
    fi
}

main "$@"
