#!/usr/bin/env bash
# Preflight network, socket isolation, and security invariant checks for Otter.

# Extract listening local address:port pairs for a given TCP port from `ss -tulpn` output.
_otter_ss_listeners_for_port() {
    local port="$1"
    local ss_output="$2"

    printf '%s\n' "$ss_output" | awk -v p=":${port}" '
        NR > 1 && ($1 == "tcp" || $1 == "LISTEN" || $2 == "LISTEN") {
            for (i = 1; i <= NF; i++) {
                if ($i ~ (p "$") && ($i ~ /^127\.0\.0\.1:/ || $i ~ /^\[::1\]:/ || $i ~ /^0\.0\.0\.0:/ || $i ~ /^\*:/ || $i ~ /^\[::\]:/ || $i ~ /^:::/ || $i ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+:/ || $i ~ /^\[.*\]:/)) {
                    print $i
                    break
                }
            }
        }
    '
}

# Verify that a port (if listening, or strictly if --require-listening) is bound ONLY to loopback.
# Usage: otter_check_loopback_only <port> [--require-listening] [ss_output]
otter_check_loopback_only() {
    local port="$1"
    shift || return 1

    local require_listening=0
    local ss_output=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --require-listening)
                require_listening=1
                shift
                ;;
            *)
                ss_output="$1"
                shift
                ;;
        esac
    done

    if [[ -z "$ss_output" ]]; then
        otter_require_cmd ss "Install iproute2 (provides 'ss')." || return 1
        ss_output="$(ss -tuln 2>/dev/null || ss -tulpn 2>/dev/null)"
    fi

    local listeners
    listeners="$(_otter_ss_listeners_for_port "$port" "$ss_output")"

    if [[ -z "$listeners" ]]; then
        if [[ "$require_listening" -eq 1 ]]; then
            log_err "Port ${port} is not listening on loopback (127.0.0.1:${port})."
            return 1
        fi
        return 0
    fi

    local addr bad=0
    while IFS= read -r addr; do
        [[ -z "$addr" ]] && continue
        case "$addr" in
            "127.0.0.1:${port}"|"[::1]:${port}")
                ;;
            *)
                log_err "Security violation: port ${port} is bound to non-loopback address '${addr}'!"
                bad=1
                ;;
        esac
    done <<< "$listeners"

    return "$bad"
}

# Return 0 if port is free (no TCP listener), 1 if already in use.
# Usage: otter_check_port_free <port> [ss_output]
otter_check_port_free() {
    local port="$1"
    local ss_output="${2:-}"

    if [[ -z "$ss_output" ]]; then
        if ! command -v ss >/dev/null 2>&1; then
            return 0
        fi
        ss_output="$(ss -tuln 2>/dev/null || true)"
    fi

    local listeners
    listeners="$(_otter_ss_listeners_for_port "$port" "$ss_output")"
    if [[ -n "$listeners" ]]; then
        return 1
    fi
    return 0
}

# Check outbound TCP/443 connectivity to Cloudflare without TLS MITM errors.
otter_check_outbound_443() {
    otter_require_cmd curl "Install curl to test outbound HTTPS connectivity." || return 1

    local err_out rc=0
    err_out="$(curl -fsSI --max-time 6 https://1.1.1.1/cdn-cgi/trace 2>&1 >/dev/null)" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        if printf '%s' "$err_out" | grep -qiE 'certificate|ssl|tls|x509'; then
            log_err "TLS verification error reaching Cloudflare edge (possible campus TLS MITM/DPI): ${err_out}"
        else
            log_warn "Could not reach Cloudflare over outbound TCP/443 (curl exit ${rc}): ${err_out}"
        fi
        return 1
    fi
    return 0
}

# Verify that an env/secret file has strict 0600 permissions (and optionally root ownership).
# Usage: otter_check_file_mode <path> [expected_mode]
otter_check_file_mode() {
    local file_path="$1"
    local expected_mode="${2:-600}"

    if [[ ! -e "$file_path" ]]; then
        log_err "File not found: ${file_path}"
        return 1
    fi

    local actual_mode
    actual_mode="$(stat -c '%a' "$file_path" 2>/dev/null || stat -f '%Lp' "$file_path" 2>/dev/null || true)"
    if [[ "$actual_mode" != "$expected_mode" ]]; then
        log_err "Insecure permissions on ${file_path}: mode=${actual_mode} (expected ${expected_mode})."
        return 1
    fi
    return 0
}
