#!/usr/bin/env bash
# Phase 4 diagnostics & security audit tool (`otter doctor`).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OTTER_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# shellcheck source=../lib/common.sh
source "${OTTER_ROOT}/lib/common.sh"
# shellcheck source=../lib/checks.sh
source "${OTTER_ROOT}/lib/checks.sh"

ENV_FILE="${OTTER_ENV_FILE:-/etc/otter.env}"
SYSTEMD_DIR="${OTTER_SYSTEMD_DIR:-/etc/systemd/system}"
RUN_USER="${SUDO_USER:-$(id -un)}"
CF_DIR=""
CS_CONFIG=""
OFFLINE=0
SS_FIXTURE=""

PASS_COUNT=0
WARN_COUNT=0
FAIL_COUNT=0

usage() {
    cat <<'EOF'
Usage: otter doctor [options]

Run end-to-end diagnostics and security checks across binaries, sockets,
permissions, network connectivity, and systemd units.

Options:
  --run-user <os_user>   OS user owning ~/.cloudflared and ~/.config/code-server
  --env-file <path>      Path to otter.env (default: /etc/otter.env)
  --systemd-dir <dir>    Path to systemd units (default: /etc/systemd/system)
  --cf-dir <dir>         Path to .cloudflared directory
  --cs-config <path>     Path to code-server config.yaml
  --offline              Skip live outbound TCP/443 probe
  -h, --help             Show this help message
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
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
            --offline)
                OFFLINE=1
                shift
                ;;
            -h | --help)
                usage
                exit 0
                ;;
            *)
                die "Unknown option for 'otter doctor': $1"
                ;;
        esac
    done
}

report_pass() {
    PASS_COUNT=$((PASS_COUNT + 1))
    printf '[PASS] %s\n' "$*"
}

report_warn() {
    WARN_COUNT=$((WARN_COUNT + 1))
    printf '[WARN] %s\n' "$*"
}

report_fail() {
    FAIL_COUNT=$((FAIL_COUNT + 1))
    printf '[FAIL] %s\n' "$*"
}

check_binaries() {
    printf '== Binaries ==\n'
    local bin path ver
    for bin in ttyd cloudflared tmux; do
        if command -v "$bin" >/dev/null 2>&1; then
            path="$(command -v "$bin")"
            if [[ -x "$path" ]]; then
                ver="$("$path" --version 2>/dev/null | head -n 1 || "$path" -V 2>/dev/null | head -n 1 || echo "installed")"
                report_pass "${bin}: ${path} (${ver})"
            else
                report_fail "${bin}: found at ${path} but is not executable"
            fi
        else
            report_warn "${bin}: not found in PATH (run 'otter install' to install Phase 1 deps)"
        fi
    done

    if command -v code-server >/dev/null 2>&1; then
        path="$(command -v code-server)"
        ver="$(code-server --version 2>/dev/null | head -n 1 || echo "installed")"
        report_pass "code-server: ${path} (${ver})"
    else
        report_warn "code-server: not installed (optional; Phase 3 only)"
    fi
}

check_sockets() {
    printf '\n== Loopback Socket Isolation ==\n'
    local ttyd_port="7681"
    if [[ -e "$ENV_FILE" ]]; then
        local env_port
        env_port="$(otter_read_env_var "$ENV_FILE" "OTTER_PORT" 2>/dev/null || true)"
        [[ -n "$env_port" ]] && ttyd_port="$env_port"
    fi

    local -a ports=("$ttyd_port")
    if [[ -f "$CS_CONFIG" || -f "${SYSTEMD_DIR}/otter-code-server.service" ]]; then
        local ide_port
        ide_port="$(otter_detect_ide_port "$CS_CONFIG")"
        [[ "$ide_port" == "$ttyd_port" ]] || ports+=("$ide_port")
    fi

    local port
    for port in "${ports[@]}"; do
        if otter_check_loopback_only "$port" "$SS_FIXTURE" >/dev/null 2>&1; then
            if otter_check_port_free "$port" "$SS_FIXTURE"; then
                report_pass "Port ${port}: not listening (no wildcard exposure)"
            else
                report_pass "Port ${port}: bound strictly to loopback (127.0.0.1 / ::1)"
            fi
        else
            report_fail "Port ${port}: exposed on non-loopback interface! Check 'ss -tulpn | grep ${port}'"
        fi
    done
}

check_configs_and_permissions() {
    printf '\n== Configs & Permissions ==\n'
    if [[ -e "$ENV_FILE" ]]; then
        if otter_check_file_mode "$ENV_FILE" "600" >/dev/null 2>&1; then
            report_pass "${ENV_FILE}: strict mode 0600"
        else
            report_fail "${ENV_FILE}: insecure permissions (expected mode 0600)"
        fi
    else
        report_warn "${ENV_FILE}: not present (Phase 2 not configured yet)"
    fi

    local cf_cfg="${CF_DIR}/config.yml"
    if [[ -f "$cf_cfg" ]]; then
        if otter_check_file_mode "$cf_cfg" "600" >/dev/null 2>&1; then
            report_pass "${cf_cfg}: mode 0600"
        else
            report_warn "${cf_cfg}: permissions are not 0600 (recommended: chmod 600)"
        fi

        if grep -Eq '^[[:space:]]*-[[:space:]]*service:[[:space:]]*http_status:404' "$cf_cfg"; then
            report_pass "${cf_cfg}: catch-all http_status:404 ingress rule present"
        else
            report_fail "${cf_cfg}: missing catch-all '- service: http_status:404' ingress rule"
        fi

        if grep -Eq '^[[:space:]]*protocol:[[:space:]]*http2' "$cf_cfg"; then
            report_pass "${cf_cfg}: transport protocol set to http2 (campus Wi-Fi safe)"
        else
            report_warn "${cf_cfg}: 'protocol: http2' not set; QUIC (UDP/7844) may fail on campus Wi-Fi"
        fi

        if grep -Eq 'service:[[:space:]]*http://(0\.0\.0\.0|\[::\])' "$cf_cfg"; then
            report_fail "${cf_cfg}: ingress targets non-loopback address"
        fi
    else
        report_warn "${cf_cfg}: not found (Phase 2 not configured yet)"
    fi

    if [[ -f "$CS_CONFIG" ]]; then
        if otter_check_file_mode "$CS_CONFIG" "600" >/dev/null 2>&1; then
            report_pass "${CS_CONFIG}: mode 0600"
        else
            report_fail "${CS_CONFIG}: insecure permissions (expected mode 0600)"
        fi

        if grep -Eq '^bind-addr:[[:space:]]*127\.0\.0\.1:' "$CS_CONFIG"; then
            report_pass "${CS_CONFIG}: bound strictly to 127.0.0.1"
        else
            report_fail "${CS_CONFIG}: bind-addr is not restricted to 127.0.0.1"
        fi

        # shellcheck disable=SC2016
        if grep -Eq '^password:' "$CS_CONFIG"; then
            report_warn "${CS_CONFIG}: plaintext 'password:' field detected (prefer 'hashed-password:')"
        elif grep -Eq '^hashed-password:[[:space:]]*"?\$argon2' "$CS_CONFIG"; then
            report_pass "${CS_CONFIG}: password hashed with argon2"
        elif grep -Eq '^hashed-password:' "$CS_CONFIG"; then
            report_warn "${CS_CONFIG}: password uses a weak unsalted SHA-256 hash (re-run 'otter ide enable' to rehash with argon2)"
        fi
    fi
}

check_network() {
    printf '\n== Network & Transport ==\n'
    if [[ "$OFFLINE" -eq 1 ]]; then
        report_warn "Skipped live outbound TCP/443 check (--offline)"
        return 0
    fi

    local err_out rc=0
    if ! command -v curl >/dev/null 2>&1; then
        report_warn "curl not installed; skipping outbound TCP/443 probe"
        return 0
    fi

    err_out="$(curl -fsSI --max-time 6 https://1.1.1.1/cdn-cgi/trace 2>&1 >/dev/null)" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        report_pass "Outbound TCP/443 to Cloudflare edge reachable without TLS errors"
    elif printf '%s' "$err_out" | grep -qiE 'certificate|ssl|tls|x509'; then
        report_fail "TLS inspection / certificate error reaching Cloudflare edge: ${err_out}"
    else
        report_warn "Could not reach Cloudflare over TCP/443 (curl exit ${rc}): ${err_out}"
    fi
}

# Read cloudflared's own startup prechecks and edge registrations from the tunnel journal
# to report whether UDP/7844 (QUIC) is usable on this network and which transport is live.
check_tunnel_transport() {
    local unit="otter-tunnel.service"
    local logs=""
    if [[ -n "${OTTER_JOURNAL_FIXTURE:-}" ]]; then
        logs="$OTTER_JOURNAL_FIXTURE"
    elif [[ -f "${SYSTEMD_DIR}/${unit}" ]] && command -v journalctl >/dev/null 2>&1; then
        logs="$(journalctl -u "$unit" -n 1000 --no-pager -o cat 2>/dev/null || true)"
    else
        return 0
    fi

    if [[ -z "$logs" ]]; then
        report_warn "No readable ${unit} logs; run 'sudo otter doctor' to check UDP/7844 (QUIC) reachability"
        return 0
    fi

    local protocol=""
    if [[ -r "${CF_DIR}/config.yml" ]]; then
        protocol="$(awk -F': *' '$1 == "protocol" { print $2; exit }' "${CF_DIR}/config.yml")"
    fi

    local udp_line
    udp_line="$(printf '%s\n' "$logs" | grep 'component="UDP Connectivity"' | tail -n 1 || true)"
    if [[ -z "$udp_line" ]]; then
        report_warn "No UDP/7844 precheck result in recent ${unit} logs"
    elif [[ "$udp_line" == *"status=pass"* ]]; then
        report_pass "UDP/7844 (QUIC) reachable from this network (cloudflared precheck)"
    elif [[ "$protocol" == "quic" ]]; then
        report_fail "UDP/7844 (QUIC) is blocked but 'protocol: quic' is configured; set 'protocol: http2'"
    elif [[ "$protocol" == "http2" ]]; then
        report_pass "UDP/7844 (QUIC) is blocked; tunnel correctly uses 'protocol: http2' over TCP/443"
    else
        report_warn "UDP/7844 (QUIC) is blocked on this network; set 'protocol: http2' for reliable connections"
    fi

    local reg_line
    reg_line="$(printf '%s\n' "$logs" | grep 'Registered tunnel connection' | tail -n 1 || true)"
    if [[ -n "$reg_line" ]]; then
        local live_proto
        live_proto="$(printf '%s\n' "$reg_line" | grep -Eo 'protocol=[a-z0-9]+' | cut -d= -f2 || true)"
        report_pass "Tunnel registered with Cloudflare edge (protocol=${live_proto:-unknown})"
    else
        report_warn "No registered edge connection in recent ${unit} logs"
    fi
}

check_systemd() {
    printf '\n== Systemd Services ==\n'
    if ! command -v systemctl >/dev/null 2>&1; then
        report_warn "systemctl not available on this host"
        return 0
    fi

    local any_unit=0 unit state
    for unit in otter-ttyd.service otter-tunnel.service otter-code-server.service; do
        if [[ -f "${SYSTEMD_DIR}/${unit}" ]]; then
            any_unit=1
            state="$(systemctl is-active "$unit" 2>/dev/null || true)"
            case "$state" in
                active)
                    report_pass "${unit}: active (running)"
                    ;;
                inactive | dead)
                    report_warn "${unit}: installed but inactive"
                    ;;
                *)
                    report_fail "${unit}: state is '${state:-unknown}'"
                    if command -v journalctl >/dev/null 2>&1; then
                        journalctl -u "$unit" -n 5 --no-pager 2>/dev/null | sed 's/^/  | /' || true
                    fi
                    ;;
            esac
        fi
    done

    if [[ "$any_unit" -eq 0 ]]; then
        report_warn "No Otter systemd units found in ${SYSTEMD_DIR}"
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

    SS_FIXTURE="${OTTER_SS_FIXTURE:-}"

    check_binaries
    check_sockets
    check_configs_and_permissions
    check_network
    check_tunnel_transport
    check_systemd

    printf '\nSummary: %d PASS, %d WARN, %d FAIL\n' "$PASS_COUNT" "$WARN_COUNT" "$FAIL_COUNT"
    [[ "$FAIL_COUNT" -eq 0 ]]
}

main "$@"
