#!/usr/bin/env bash
# Phase 3 installer: installs code-server, writes hardened 127.0.0.1 config.yaml
# with hashed password auth, and installs otter-code-server.service.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OTTER_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# shellcheck source=../lib/common.sh
source "${OTTER_ROOT}/lib/common.sh"
# shellcheck source=../lib/checks.sh
source "${OTTER_ROOT}/lib/checks.sh"
# shellcheck source=../lib/template.sh
source "${OTTER_ROOT}/lib/template.sh"

IDE_PORT="8080"
AUTO_PASS=0
SKIP_INSTALL=0
NO_START=0
DRY_RUN=0
DRY_RUN_DIR=""
RUN_USER="${SUDO_USER:-$(id -un)}"
CONFIG_PATH=""
SYSTEMD_DIR="/etc/systemd/system"
CODE_SERVER_VERSION="${OTTER_CODE_SERVER_VERSION:-4.150.0}"

_CS_TMP_DIR=""
_cs_cleanup() {
    if [[ -n "$_CS_TMP_DIR" && -d "$_CS_TMP_DIR" ]]; then
        rm -rf "$_CS_TMP_DIR"
    fi
}

usage() {
    cat <<'EOF'
Usage: install-code-server.sh [options]

Install code-server and write a loopback-only hardened configuration + systemd unit.

Options:
  --port <port>             Local loopback port for code-server (default: 8080)
  --auto-pass               Generate a random 24-char password automatically
  --run-user <os_user>      Linux user to run code-server (default: current non-root user)
  --config-path <path>      Target config.yaml path (default: ~/.config/code-server/config.yaml)
  --systemd-dir <dir>       Target systemd unit directory (default: /etc/systemd/system)
  --skip-install            Skip downloading code-server if already installed
  --version <ver|latest>    code-server release to install (default: pinned 4.150.0)
  --no-start                Install config & unit without enabling/starting the service
  --dry-run                 Validate and render config/unit without modifying host
  --dry-run-dir <dir>       Write dry-run artifacts to <dir>
  -h, --help                Show this help message
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --port)
                [[ $# -ge 2 ]] || die "--port requires a value"
                IDE_PORT="$2"
                shift 2
                ;;
            --auto-pass)
                AUTO_PASS=1
                shift
                ;;
            --run-user)
                [[ $# -ge 2 ]] || die "--run-user requires a value"
                RUN_USER="$2"
                shift 2
                ;;
            --config-path)
                [[ $# -ge 2 ]] || die "--config-path requires a path"
                CONFIG_PATH="$2"
                shift 2
                ;;
            --systemd-dir)
                [[ $# -ge 2 ]] || die "--systemd-dir requires a directory"
                SYSTEMD_DIR="$2"
                shift 2
                ;;
            --skip-install)
                SKIP_INSTALL=1
                shift
                ;;
            --version)
                [[ $# -ge 2 ]] || die "--version requires a value"
                CODE_SERVER_VERSION="$2"
                shift 2
                ;;
            --no-start)
                NO_START=1
                shift
                ;;
            --dry-run)
                DRY_RUN=1
                shift
                ;;
            --dry-run-dir)
                [[ $# -ge 2 ]] || die "--dry-run-dir requires a directory"
                DRY_RUN=1
                DRY_RUN_DIR="$2"
                shift 2
                ;;
            -h | --help)
                usage
                exit 0
                ;;
            *)
                die "Unknown option for install-code-server.sh: $1"
                ;;
        esac
    done
}

prompt_ide_password() {
    local pass="" pass_confirm=""
    if [[ "$AUTO_PASS" -eq 1 ]]; then
        pass="$(otter_generate_passphrase)"
        log_info "Generated code-server password (save it now): ${pass}"
    else
        IFS= read -rsp "code-server password (leave empty to auto-generate): " pass
        printf '\n' >&2
        if [[ -z "$pass" ]]; then
            pass="$(otter_generate_passphrase)"
            log_info "Generated code-server password (save it now): ${pass}"
        else
            IFS= read -rsp "Confirm code-server password: " pass_confirm
            printf '\n' >&2
            if [[ "$pass" != "$pass_confirm" ]]; then
                die "Passwords did not match."
            fi
        fi
    fi

    if [[ "$DRY_RUN" -eq 1 ]] && ! command -v argon2 >/dev/null 2>&1; then
        log_warn "[dry-run] argon2 not installed; writing a placeholder hash (a real install installs argon2)."
        # shellcheck disable=SC2016
        IDE_HASHED_PASSWORD='$argon2id$DRY-RUN-PLACEHOLDER'
    else
        IDE_HASHED_PASSWORD="$(otter_hash_code_server_password "$pass")"
    fi
    unset pass pass_confirm
}

ensure_argon2() {
    if command -v argon2 >/dev/null 2>&1; then
        return 0
    fi
    otter_pkg_install argon2 || die "argon2 is required to hash the code-server password securely."
    otter_require_cmd argon2 "argon2 binary not found on PATH after install."
}

install_code_server_binary() {
    if [[ "$SKIP_INSTALL" -eq 1 ]] || command -v code-server >/dev/null 2>&1; then
        if command -v code-server >/dev/null 2>&1; then
            log_ok "code-server already installed ($(command -v code-server))."
            return 0
        fi
        if [[ "$DRY_RUN" -eq 1 ]]; then
            return 0
        fi
    fi

    otter_require_cmd curl "Install curl to download code-server."
    local installer_script="${_CS_TMP_DIR}/install-cs.sh"
    log_info "Downloading official code-server installer..."
    curl -fsSL https://code-server.dev/install.sh -o "$installer_script"
    [[ -s "$installer_script" ]] || die "Downloaded code-server installer script was empty."

    log_info "Running code-server installer..."
    if [[ "$CODE_SERVER_VERSION" == "latest" ]]; then
        sh "$installer_script"
    else
        sh "$installer_script" --version "$CODE_SERVER_VERSION"
    fi

    if ! command -v code-server >/dev/null 2>&1; then
        if [[ -x "${HOME}/.local/bin/code-server" ]]; then
            export PATH="${HOME}/.local/bin:${PATH}"
        fi
    fi
    otter_require_cmd code-server "code-server binary not found on PATH after install."
    log_ok "Installed code-server ($(code-server --version 2>/dev/null | head -n 1 || echo 'ok'))."
}

main() {
    parse_args "$@"
    if [[ "$CODE_SERVER_VERSION" != "latest" && ! "$CODE_SERVER_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        die "Invalid code-server version '${CODE_SERVER_VERSION}' (expected X.Y.Z or 'latest')."
    fi
    otter_detect_arch
    otter_validate_port "$IDE_PORT"

    otter_resolve_user_info "$RUN_USER"
    local run_group="$OTTER_TARGET_GROUP"
    local run_home="$OTTER_TARGET_HOME"

    if [[ -z "$CONFIG_PATH" ]]; then
        CONFIG_PATH="${run_home}/.config/code-server/config.yaml"
    fi

    _CS_TMP_DIR="$(mktemp -d)"
    chmod 700 "$_CS_TMP_DIR"
    trap _cs_cleanup EXIT

    local cs_bin=""
    if [[ "$DRY_RUN" -eq 1 ]]; then
        cs_bin="$(command -v code-server 2>/dev/null || printf '/usr/bin/code-server')"
    else
        install_code_server_binary
        cs_bin="$(command -v code-server)"
        ensure_argon2
    fi

    prompt_ide_password

    local tmp_cfg="${_CS_TMP_DIR}/config.yaml"
    local tmp_unit="${_CS_TMP_DIR}/otter-code-server.service"

    otter_render_template "${OTTER_ROOT}/templates/code-server-config.yaml.tmpl" "$tmp_cfg" \
        "IDE_PORT=${IDE_PORT}" \
        "HASHED_PASSWORD=${IDE_HASHED_PASSWORD}"
    chmod 600 "$tmp_cfg"
    unset IDE_HASHED_PASSWORD

    otter_render_template "${OTTER_ROOT}/systemd/otter-code-server.service.tmpl" "$tmp_unit" \
        "RUN_USER=${RUN_USER}" \
        "RUN_GROUP=${run_group}" \
        "RUN_HOME=${run_home}" \
        "CODE_SERVER_BIN=${cs_bin}" \
        "CODE_SERVER_CONFIG=${CONFIG_PATH}"

    if [[ "$DRY_RUN" -eq 1 ]]; then
        if [[ -n "$DRY_RUN_DIR" ]]; then
            mkdir -p "$DRY_RUN_DIR"
            install -m 0600 "$tmp_cfg" "${DRY_RUN_DIR}/code-server-config.yaml"
            install -m 0644 "$tmp_unit" "${DRY_RUN_DIR}/otter-code-server.service"
            log_ok "[dry-run] Rendered Phase 3 code-server artifacts into ${DRY_RUN_DIR}"
        else
            log_ok "[dry-run] Validated code-server config (127.0.0.1:${IDE_PORT}) and systemd unit."
        fi
        return 0
    fi

    log_info "Writing hardened code-server config to ${CONFIG_PATH} (mode 0600)..."
    otter_install_file "$tmp_cfg" "$CONFIG_PATH" "0600" "${RUN_USER}:${run_group}"
    otter_check_file_mode "$CONFIG_PATH" "600"

    log_info "Installing ${SYSTEMD_DIR}/otter-code-server.service..."
    otter_install_file "$tmp_unit" "${SYSTEMD_DIR}/otter-code-server.service" "0644" "root:root"

    otter_require_cmd systemctl "systemd is required."
    otter_run_privileged systemctl daemon-reload

    if [[ "$NO_START" -eq 0 ]]; then
        otter_run_privileged systemctl enable --now otter-code-server.service
        local waited=0
        while [[ "$waited" -lt 40 ]]; do
            if ! otter_check_port_free "$IDE_PORT"; then
                break
            fi
            sleep 0.25
            waited=$((waited + 1))
        done
        otter_check_loopback_only "$IDE_PORT" --require-listening
        log_ok "otter-code-server.service listening exclusively on 127.0.0.1:${IDE_PORT}."
    fi
}

main "$@"
