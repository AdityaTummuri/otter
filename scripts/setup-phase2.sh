#!/usr/bin/env bash
# Phase 2 durable setup: Cloudflare named tunnel, DNS route, /etc/otter.env (0600),
# ~/.cloudflared/config.yml, and systemd boot-persistent services.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OTTER_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# shellcheck source=../lib/common.sh
source "${OTTER_ROOT}/lib/common.sh"
# shellcheck source=../lib/checks.sh
source "${OTTER_ROOT}/lib/checks.sh"
# shellcheck source=../lib/template.sh
source "${OTTER_ROOT}/lib/template.sh"

DOMAIN=""
TUNNEL_NAME="otter"
AUTH_USER="otter"
AUTO_PASS=0
NO_BASIC_AUTH=0
RUN_USER="${SUDO_USER:-$(id -un)}"
PORT="7681"
PROTOCOL="http2"
TMUX_SESSION="otter"
SKIP_LOGIN=0
DRY_RUN=0
DRY_RUN_DIR=""
ENV_FILE="/etc/otter.env"
SYSTEMD_DIR="/etc/systemd/system"
CF_DIR=""

_SETUP_TMP_DIR=""
_setup_cleanup() {
    if [[ -n "$_SETUP_TMP_DIR" && -d "$_SETUP_TMP_DIR" ]]; then
        rm -rf "$_SETUP_TMP_DIR"
    fi
}

usage() {
    cat <<'EOF'
Usage: otter setup [options]

Configure a durable Phase 2 Otter deployment (named Cloudflare Tunnel + systemd).

Options:
  --domain <domain>         Base domain managed in Cloudflare DNS (creates term.<domain>)
  --tunnel-name <name>      Cloudflare Tunnel name (default: otter)
  --user <username>         ttyd Basic Auth username (default: otter)
  --auto-pass               Generate a random 24-char passphrase automatically
  --no-basic-auth           Disable ttyd HTTP Basic Auth (use ONLY after Cloudflare Access is active)
  --run-user <os_user>      Linux user to run ttyd & cloudflared (default: current non-root user)
  --port <port>             Local loopback port for ttyd (default: 7681)
  --protocol <proto>        cloudflared transport: http2, auto, quic (default: http2)
  --session <name>          tmux session name (default: otter)
  --skip-login              Skip `cloudflared tunnel login` even if checking cert interactively
  --env-file <path>         Path for env file (default: /etc/otter.env)
  --systemd-dir <dir>       Path for systemd units (default: /etc/systemd/system)
  --cf-dir <dir>            Path for cloudflared directory (default: <run-user home>/.cloudflared)
  --dry-run                 Render configs without touching Cloudflare, /etc, or systemd
  --dry-run-dir <dir>       Write dry-run rendered artifacts to <dir> for inspection
  -h, --help                Show this help message
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --domain)
                [[ $# -ge 2 ]] || die "--domain requires a value"
                DOMAIN="$2"
                shift 2
                ;;
            --tunnel-name)
                [[ $# -ge 2 ]] || die "--tunnel-name requires a value"
                TUNNEL_NAME="$2"
                shift 2
                ;;
            --user)
                [[ $# -ge 2 ]] || die "--user requires a value"
                AUTH_USER="$2"
                shift 2
                ;;
            --auto-pass)
                AUTO_PASS=1
                shift
                ;;
            --no-basic-auth)
                NO_BASIC_AUTH=1
                shift
                ;;
            --run-user)
                [[ $# -ge 2 ]] || die "--run-user requires a value"
                RUN_USER="$2"
                shift 2
                ;;
            --port)
                [[ $# -ge 2 ]] || die "--port requires a value"
                PORT="$2"
                shift 2
                ;;
            --protocol)
                [[ $# -ge 2 ]] || die "--protocol requires a value"
                PROTOCOL="$2"
                shift 2
                ;;
            --session)
                [[ $# -ge 2 ]] || die "--session requires a value"
                TMUX_SESSION="$2"
                shift 2
                ;;
            --skip-login)
                SKIP_LOGIN=1
                shift
                ;;
            --env-file)
                [[ $# -ge 2 ]] || die "--env-file requires a value"
                ENV_FILE="$2"
                shift 2
                ;;
            --systemd-dir)
                [[ $# -ge 2 ]] || die "--systemd-dir requires a value"
                SYSTEMD_DIR="$2"
                shift 2
                ;;
            --cf-dir)
                [[ $# -ge 2 ]] || die "--cf-dir requires a value"
                CF_DIR="$2"
                shift 2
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
            -h|--help)
                usage
                exit 0
                ;;
            *)
                die "Unknown option for 'otter setup': $1 (see 'otter setup --help')"
                ;;
        esac
    done
}

resolve_run_user_info() {
    if ! id "$RUN_USER" >/dev/null 2>&1; then
        die "Target OS user '${RUN_USER}' does not exist."
    fi

    RUN_GROUP="$(id -gn "$RUN_USER")"
    if command -v getent >/dev/null 2>&1; then
        RUN_HOME="$(getent passwd "$RUN_USER" | cut -d: -f6)"
    else
        RUN_HOME="$HOME"
    fi
    [[ -n "$RUN_HOME" && -d "$RUN_HOME" ]] || die "Could not resolve home directory for user '${RUN_USER}'."

    if [[ -z "$CF_DIR" ]]; then
        CF_DIR="${RUN_HOME}/.cloudflared"
    fi

    if [[ "$RUN_USER" == "root" ]]; then
        log_warn "Running ttyd/cloudflared as 'root' is discouraged. Consider passing --run-user <non-root-user>."
    fi
}

run_as_target_user() {
    if [[ "$(id -un)" == "$RUN_USER" ]]; then
        "$@"
    elif otter_is_root; then
        sudo -u "$RUN_USER" -H "$@"
    else
        die "Cannot switch to user '${RUN_USER}' without root privileges."
    fi
}

install_privileged_file() {
    local src="$1"
    local dst="$2"
    local mode="$3"
    local owner="${4:-root:root}"

    local dst_dir
    dst_dir="$(dirname "$dst")"
    if [[ -w "$dst_dir" ]] && otter_is_root; then
        install -d -m 0755 "$dst_dir"
        install -m "$mode" -o "${owner%%:*}" -g "${owner#*:}" "$src" "$dst"
    else
        otter_run_privileged install -d -m 0755 "$dst_dir"
        otter_run_privileged install -m "$mode" -o "${owner%%:*}" -g "${owner#*:}" "$src" "$dst"
    fi
}

extract_tunnel_uuid() {
    local cfd_bin="$1"
    local tunnel_name="$2"
    local list_out=""

    list_out="$(run_as_target_user "$cfd_bin" tunnel list 2>/dev/null || true)"
    printf '%s\n' "$list_out" | awk -v name="$tunnel_name" '
        $2 == name && $1 ~ /^[0-9a-fA-F-]+$/ { print $1; exit }
    '
}

setup_cloudflare_tunnel() {
    local cfd_bin="$1"

    run_as_target_user mkdir -p "$CF_DIR"
    run_as_target_user chmod 700 "$CF_DIR"

    if [[ ! -f "${CF_DIR}/cert.pem" ]]; then
        if [[ "$SKIP_LOGIN" -eq 1 ]]; then
            die "Cloudflare origin cert not found at ${CF_DIR}/cert.pem (remove --skip-login to authenticate)."
        fi
        log_info "Opening Cloudflare browser login (`cloudflared tunnel login`)..."
        run_as_target_user "$cfd_bin" tunnel login
        [[ -f "${CF_DIR}/cert.pem" ]] || die "Expected ${CF_DIR}/cert.pem after login, but it was not created."
    else
        log_ok "Found existing Cloudflare origin cert at ${CF_DIR}/cert.pem."
    fi

    TUNNEL_UUID="$(extract_tunnel_uuid "$cfd_bin" "$TUNNEL_NAME")"
    if [[ -z "$TUNNEL_UUID" ]]; then
        log_info "Creating named Cloudflare tunnel '${TUNNEL_NAME}'..."
        run_as_target_user "$cfd_bin" tunnel create "$TUNNEL_NAME"
        TUNNEL_UUID="$(extract_tunnel_uuid "$cfd_bin" "$TUNNEL_NAME")"
    else
        log_ok "Reusing existing tunnel '${TUNNEL_NAME}' (${TUNNEL_UUID})."
    fi

    [[ -n "$TUNNEL_UUID" ]] || die "Could not determine tunnel UUID for '${TUNNEL_NAME}'."
    CREDENTIALS_FILE="${CF_DIR}/${TUNNEL_UUID}.json"
    [[ -f "$CREDENTIALS_FILE" ]] || die "Tunnel credentials file not found: ${CREDENTIALS_FILE}"

    log_info "Routing DNS term.${DOMAIN} -> tunnel '${TUNNEL_NAME}'..."
    if ! run_as_target_user "$cfd_bin" tunnel route dns --overwrite-dns "$TUNNEL_NAME" "term.${DOMAIN}" 2>/dev/null; then
        run_as_target_user "$cfd_bin" tunnel route dns "$TUNNEL_NAME" "term.${DOMAIN}"
    fi
    log_ok "DNS route configured for term.${DOMAIN}."
}

main() {
    parse_args "$@"

    otter_validate_port "$PORT"
    otter_validate_protocol "$PROTOCOL"

    if [[ ! "$TUNNEL_NAME" =~ ^[A-Za-z0-9_-]+$ ]]; then
        die "Invalid --tunnel-name '${TUNNEL_NAME}'. Use letters, digits, '-' or '_'."
    fi

    if [[ -z "$DOMAIN" ]]; then
        read -rp "Base domain managed on Cloudflare (e.g. example.com): " DOMAIN
    fi
    if [[ ! "$DOMAIN" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$ ]]; then
        die "Invalid domain '${DOMAIN}'. Expected e.g. example.com"
    fi

    resolve_run_user_info

    local ttyd_bin cloudflared_bin tmux_bin
    if [[ "$DRY_RUN" -eq 1 ]]; then
        ttyd_bin="$(command -v ttyd 2>/dev/null || printf '/usr/local/bin/ttyd')"
        cloudflared_bin="$(command -v cloudflared 2>/dev/null || printf '/usr/local/bin/cloudflared')"
        tmux_bin="$(command -v tmux 2>/dev/null || printf '/usr/bin/tmux')"
    else
        otter_require_cmd ttyd "Run 'otter install' first."
        otter_require_cmd cloudflared "Run 'otter install' first."
        otter_require_cmd tmux "Install tmux or run 'otter install'."
        otter_require_cmd systemctl "systemd is required for Phase 2 durable services."
        ttyd_bin="$(command -v ttyd)"
        cloudflared_bin="$(command -v cloudflared)"
        tmux_bin="$(command -v tmux)"

        log_info "Checking outbound TCP/443 connectivity to Cloudflare edge..."
        if otter_check_outbound_443; then
            log_ok "Outbound TCP/443 reachable."
        else
            log_warn "Outbound check failed; tunnel login/create may fail."
        fi
    fi

    local ttyd_cred="" ttyd_auth_args="" cred_user="$AUTH_USER"
    if [[ "$NO_BASIC_AUTH" -eq 1 ]]; then
        log_warn "ttyd HTTP Basic Auth disabled (--no-basic-auth). Protect term.${DOMAIN} with Cloudflare Access before exposing it."
    else
        otter_prompt_credentials "$AUTH_USER" "$AUTH_USER" "$AUTO_PASS"
        cred_user="$OTTER_CRED_USER"
        ttyd_cred="${OTTER_CRED_USER}:${OTTER_CRED_PASS}"
        # shellcheck disable=SC2016
        ttyd_auth_args='-c ${TTYD_CRED}'
        unset OTTER_CRED_PASS
    fi

    _SETUP_TMP_DIR="$(mktemp -d)"
    chmod 700 "$_SETUP_TMP_DIR"
    trap _setup_cleanup EXIT

    if [[ "$DRY_RUN" -eq 1 ]]; then
        TUNNEL_UUID="00000000-0000-0000-0000-000000000000"
        CREDENTIALS_FILE="${CF_DIR}/${TUNNEL_UUID}.json"
    else
        setup_cloudflare_tunnel "$cloudflared_bin"
    fi

    local tmp_env="${_SETUP_TMP_DIR}/otter.env"
    local tmp_cf="${_SETUP_TMP_DIR}/config.yml"
    local tmp_ttyd_unit="${_SETUP_TMP_DIR}/otter-ttyd.service"
    local tmp_cfd_unit="${_SETUP_TMP_DIR}/otter-tunnel.service"
    local cf_config_path="${CF_DIR}/config.yml"
    local tmux_conf="${OTTER_ROOT}/templates/tmux.conf"

    otter_render_template "${OTTER_ROOT}/templates/otter.env.tmpl" "$tmp_env" \
        "DOMAIN=${DOMAIN}" \
        "TUNNEL_NAME=${TUNNEL_NAME}" \
        "PROTOCOL=${PROTOCOL}" \
        "TTYD_PORT=${PORT}" \
        "TMUX_SESSION=${TMUX_SESSION}" \
        "USER=${cred_user}" \
        "TTYD_CRED=${ttyd_cred}"
    chmod 600 "$tmp_env"
    unset ttyd_cred

    otter_render_template "${OTTER_ROOT}/templates/cloudflared-config.yml.tmpl" "$tmp_cf" \
        "TUNNEL_NAME=${TUNNEL_NAME}" \
        "CREDENTIALS_FILE=${CREDENTIALS_FILE}" \
        "PROTOCOL=${PROTOCOL}" \
        "DOMAIN=${DOMAIN}" \
        "TTYD_PORT=${PORT}"

    otter_render_template "${OTTER_ROOT}/systemd/otter-ttyd.service.tmpl" "$tmp_ttyd_unit" \
        "RUN_USER=${RUN_USER}" \
        "RUN_GROUP=${RUN_GROUP}" \
        "RUN_HOME=${RUN_HOME}" \
        "ENV_FILE=${ENV_FILE}" \
        "TTYD_BIN=${ttyd_bin}" \
        "TTYD_PORT=${PORT}" \
        "TTYD_AUTH_ARGS=${ttyd_auth_args}" \
        "TMUX_BIN=${tmux_bin}" \
        "TMUX_CONF=${tmux_conf}" \
        "TMUX_SESSION=${TMUX_SESSION}"

    otter_render_template "${OTTER_ROOT}/systemd/otter-tunnel.service.tmpl" "$tmp_cfd_unit" \
        "RUN_USER=${RUN_USER}" \
        "RUN_GROUP=${RUN_GROUP}" \
        "RUN_HOME=${RUN_HOME}" \
        "CLOUDFLARED_BIN=${cloudflared_bin}" \
        "CONFIG_PATH=${cf_config_path}" \
        "TUNNEL_NAME=${TUNNEL_NAME}"

    if [[ "$DRY_RUN" -eq 1 ]]; then
        if [[ -n "$DRY_RUN_DIR" ]]; then
            mkdir -p "$DRY_RUN_DIR"
            install -m 0600 "$tmp_env" "${DRY_RUN_DIR}/otter.env"
            install -m 0600 "$tmp_cf" "${DRY_RUN_DIR}/config.yml"
            install -m 0644 "$tmp_ttyd_unit" "${DRY_RUN_DIR}/otter-ttyd.service"
            install -m 0644 "$tmp_cfd_unit" "${DRY_RUN_DIR}/otter-tunnel.service"
            log_ok "[dry-run] Rendered Phase 2 artifacts into ${DRY_RUN_DIR}"
        else
            log_ok "[dry-run] Validated & rendered Phase 2 configs for term.${DOMAIN} (tunnel=${TUNNEL_NAME}, protocol=${PROTOCOL}, user=${RUN_USER})."
        fi
        return 0
    fi

    log_info "Installing ${ENV_FILE} (mode 0600, root:root)..."
    install_privileged_file "$tmp_env" "$ENV_FILE" "0600" "root:root"
    otter_check_file_mode "$ENV_FILE" "600"

    log_info "Installing ${cf_config_path}..."
    install -m 0600 "$tmp_cf" "$cf_config_path" 2>/dev/null || install_privileged_file "$tmp_cf" "$cf_config_path" "0600" "${RUN_USER}:${RUN_GROUP}"

    log_info "Installing systemd units into ${SYSTEMD_DIR}..."
    install_privileged_file "$tmp_ttyd_unit" "${SYSTEMD_DIR}/otter-ttyd.service" "0644" "root:root"
    install_privileged_file "$tmp_cfd_unit" "${SYSTEMD_DIR}/otter-tunnel.service" "0644" "root:root"

    log_info "Reloading systemd and enabling otter-ttyd + otter-tunnel..."
    otter_run_privileged systemctl daemon-reload
    otter_run_privileged systemctl enable --now otter-ttyd.service otter-tunnel.service

    local waited=0
    while [[ "$waited" -lt 25 ]]; do
        if ! otter_check_port_free "$PORT"; then
            break
        fi
        sleep 0.2
        waited=$((waited + 1))
    done
    otter_check_loopback_only "$PORT" --require-listening

    printf '\n' >&2
    log_ok "Phase 2 services are running!"
    printf '  Hostname: https://term.%s\n' "$DOMAIN" >&2
    printf '  Env file: %s (mode 0600)\n' "$ENV_FILE" >&2
    printf '  Config:   %s\n' "$cf_config_path" >&2
    printf '\nIMPORTANT NEXT STEP:\n' >&2
    printf '  Lock https://term.%s behind Cloudflare Zero Trust Access (Email OTP / IdP)\n' "$DOMAIN" >&2
    printf '  before using it from external networks. See: %s/docs/CLOUDFLARE_ACCESS_SETUP.md\n\n' "$OTTER_ROOT" >&2
}

main "$@"
