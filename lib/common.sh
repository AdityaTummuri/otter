#!/usr/bin/env bash
# Shared utilities, logging, and OS/architecture helpers for Otter.

# shellcheck disable=SC2034
OTTER_VERSION="0.1.0"

# Determine repository root relative to this library file if not already set.
if [[ -z "${OTTER_ROOT:-}" ]]; then
    OTTER_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi

_otter_use_color() {
    [[ -t 2 && -z "${NO_COLOR:-}" ]]
}

log_info() {
    if _otter_use_color; then
        printf '\033[1;34m[otter]\033[0m %s\n' "$*" >&2
    else
        printf '[otter] %s\n' "$*" >&2
    fi
}

log_ok() {
    if _otter_use_color; then
        printf '\033[1;32m[ok]\033[0m %s\n' "$*" >&2
    else
        printf '[ok] %s\n' "$*" >&2
    fi
}

log_warn() {
    if _otter_use_color; then
        printf '\033[1;33m[warn]\033[0m %s\n' "$*" >&2
    else
        printf '[warn] %s\n' "$*" >&2
    fi
}

log_err() {
    if _otter_use_color; then
        printf '\033[1;31m[err]\033[0m %s\n' "$*" >&2
    else
        printf '[err] %s\n' "$*" >&2
    fi
}

die() {
    log_err "$*"
    exit 1
}

# Normalize host architecture into ttyd and cloudflared release naming.
# Sets: OTTER_ARCH, OTTER_TTYD_ARCH, OTTER_CFD_ARCH
otter_detect_arch() {
    local raw_arch="${OTTER_ARCH_OVERRIDE:-$(uname -m)}"
    case "$raw_arch" in
        x86_64|amd64)
            OTTER_ARCH="x86_64"
            OTTER_TTYD_ARCH="x86_64"
            OTTER_CFD_ARCH="amd64"
            ;;
        aarch64|arm64)
            OTTER_ARCH="aarch64"
            OTTER_TTYD_ARCH="aarch64"
            OTTER_CFD_ARCH="arm64"
            ;;
        *)
            log_err "Unsupported CPU architecture: ${raw_arch} (supported: x86_64, aarch64)"
            return 1
            ;;
    esac
}

otter_require_cmd() {
    local cmd="$1"
    local hint="${2:-}"
    if ! command -v "$cmd" >/dev/null 2>&1; then
        if [[ -n "$hint" ]]; then
            log_err "Missing required command '${cmd}'. ${hint}"
        else
            log_err "Missing required command '${cmd}'."
        fi
        return 1
    fi
}

otter_require_cmds() {
    local missing=0
    local cmd
    for cmd in "$@"; do
        if ! otter_require_cmd "$cmd"; then
            missing=1
        fi
    done
    return "$missing"
}

otter_is_root() {
    [[ "$(id -u)" -eq 0 ]]
}

otter_sudo_prefix() {
    if otter_is_root; then
        printf ''
        return 0
    fi
    if command -v sudo >/dev/null 2>&1; then
        printf 'sudo'
        return 0
    fi
    log_err "Root privileges or 'sudo' are required for this operation."
    return 1
}

otter_run_privileged() {
    if otter_is_root; then
        "$@"
    else
        otter_require_cmd sudo "Run as root or install sudo."
        sudo "$@"
    fi
}

otter_detect_pkg_manager() {
    if command -v apt-get >/dev/null 2>&1; then
        printf 'apt'
    elif command -v dnf >/dev/null 2>&1; then
        printf 'dnf'
    elif command -v pacman >/dev/null 2>&1; then
        printf 'pacman'
    elif command -v zypper >/dev/null 2>&1; then
        printf 'zypper'
    else
        printf 'unknown'
    fi
}

otter_generate_passphrase() {
    if command -v openssl >/dev/null 2>&1; then
        openssl rand -base64 24 | tr -d '=+/\n' | cut -c1-24
    else
        LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 24
    fi
}
