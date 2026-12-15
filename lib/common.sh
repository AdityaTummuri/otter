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
        x86_64 | amd64)
            OTTER_ARCH="x86_64"
            OTTER_TTYD_ARCH="x86_64"
            OTTER_CFD_ARCH="amd64"
            ;;
        aarch64 | arm64)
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

otter_validate_port() {
    local port="$1"
    if [[ ! "$port" =~ ^[0-9]+$ ]] || [[ "$port" -lt 1024 || "$port" -gt 65535 ]]; then
        log_err "Invalid port '${port}'. Choose an unprivileged port between 1024 and 65535."
        return 1
    fi
}

otter_validate_protocol() {
    local protocol="$1"
    case "$protocol" in
        http2 | auto | quic) return 0 ;;
        *)
            log_err "Invalid protocol '${protocol}'. Expected: http2, auto, or quic."
            return 1
            ;;
    esac
}

# Prompt or auto-generate Basic Auth credentials without echoing secrets.
# Sets global variables: OTTER_CRED_USER, OTTER_CRED_PASS
otter_prompt_credentials() {
    local default_user="${1:-otter}"
    local given_user="${2:-}"
    local auto_pass="${3:-0}"

    local username="$given_user"
    if [[ -z "$username" ]]; then
        read -rp "Basic Auth username [${default_user}]: " username
        username="${username:-$default_user}"
    fi
    if [[ -z "$username" || "$username" == *:* || "$username" == *$'\n'* || "$username" == *\\* || "$username" =~ [[:space:]] ]]; then
        log_err "Username must be non-empty and must not contain ':', '\\', or whitespace."
        return 1
    fi

    local passphrase=""
    if [[ "$auto_pass" -eq 1 ]]; then
        passphrase="$(otter_generate_passphrase)"
        log_info "Generated passphrase for '${username}': ${passphrase}"
    else
        local pass_confirm=""
        IFS= read -rsp "Basic Auth passphrase for '${username}' (leave empty to auto-generate): " passphrase
        printf '\n' >&2
        if [[ -z "$passphrase" ]]; then
            passphrase="$(otter_generate_passphrase)"
            log_info "Generated passphrase for '${username}': ${passphrase}"
        else
            IFS= read -rsp "Confirm passphrase: " pass_confirm
            printf '\n' >&2
            if [[ "$passphrase" != "$pass_confirm" ]]; then
                log_err "Passphrases did not match."
                return 1
            fi
        fi
    fi

    # systemd's EnvironmentFile parser drops backslashes and trims surrounding
    # whitespace, so such passphrases would silently stop matching in otter-ttyd.
    if [[ "$passphrase" == *$'\n'* || "$passphrase" == *\\* ]]; then
        log_err "Passphrase must not contain newlines or backslashes."
        return 1
    fi
    if [[ "$passphrase" =~ ^[[:space:]] || "$passphrase" =~ [[:space:]]$ ]]; then
        log_err "Passphrase must not start or end with whitespace."
        return 1
    fi

    OTTER_CRED_USER="$username"
    OTTER_CRED_PASS="$passphrase"
}

# Resolve target OS user's primary group and home directory.
# Sets global variables: OTTER_TARGET_GROUP, OTTER_TARGET_HOME
otter_resolve_user_info() {
    local target_user="$1"
    if ! id "$target_user" >/dev/null 2>&1; then
        log_err "Target OS user '${target_user}' does not exist."
        return 1
    fi
    OTTER_TARGET_GROUP="$(id -gn "$target_user")"
    if command -v getent >/dev/null 2>&1; then
        OTTER_TARGET_HOME="$(getent passwd "$target_user" | cut -d: -f6)"
    else
        OTTER_TARGET_HOME="$HOME"
    fi
    if [[ -z "$OTTER_TARGET_HOME" || ! -d "$OTTER_TARGET_HOME" ]]; then
        log_err "Could not resolve home directory for user '${target_user}'."
        return 1
    fi
}

otter_run_as_user() {
    local target_user="$1"
    shift
    if [[ "$(id -un)" == "$target_user" ]]; then
        "$@"
    elif otter_is_root; then
        sudo -u "$target_user" -H "$@"
    else
        log_err "Cannot switch to user '${target_user}' without root privileges."
        return 1
    fi
}

otter_install_file() {
    local src="$1"
    local dst="$2"
    local mode="$3"
    local owner="${4:-root:root}"

    local owner_user="${owner%%:*}"
    local owner_group="${owner#*:}"

    local dst_dir
    dst_dir="$(dirname "$dst")"

    # Only create a missing parent directory; never re-chmod an existing one
    # (e.g. ~/.cloudflared is deliberately 0700). Directories for user-owned files
    # are created as that user so no root-owned dirs end up inside their home.
    if [[ ! -d "$dst_dir" ]]; then
        if [[ "$owner_user" != "root" ]] && { otter_is_root || [[ "$owner_user" == "$(id -un)" ]]; }; then
            otter_run_as_user "$owner_user" mkdir -p "$dst_dir"
        else
            otter_run_privileged mkdir -p "$dst_dir"
        fi
    fi

    if otter_is_root; then
        install -m "$mode" -o "$owner_user" -g "$owner_group" "$src" "$dst"
    elif [[ -w "$dst_dir" && "$dst" != /etc/* && "$owner" == "$(id -un):$(id -gn)" ]]; then
        install -m "$mode" "$src" "$dst"
    else
        otter_run_privileged install -m "$mode" -o "$owner_user" -g "$owner_group" "$src" "$dst"
    fi
}

# Read a KEY=VALUE entry from an env file (returns empty if missing).
otter_read_env_var() {
    local env_file="$1"
    local key="$2"
    local content=""

    if [[ -r "$env_file" ]]; then
        content="$(cat "$env_file")"
    elif [[ -e "$env_file" ]] || otter_run_privileged test -f "$env_file" 2>/dev/null; then
        content="$(otter_run_privileged cat "$env_file")"
    else
        return 1
    fi

    printf '%s\n' "$content" | awk -F= -v k="$key" '$1 == k { sub(/^[^=]*=/, ""); print; exit }'
}

# Print the loopback port code-server binds to (from its config.yaml bind-addr), default 8080.
otter_detect_ide_port() {
    local cs_config="${1:-}"
    local port=""
    if [[ -n "$cs_config" && -r "$cs_config" ]]; then
        port="$(awk -F: '/^bind-addr:/ { gsub(/[^0-9]/, "", $NF); print $NF; exit }' "$cs_config")"
    fi
    printf '%s\n' "${port:-8080}"
}

# Install a distro package (same name across apt/dnf/pacman/zypper) via the detected package manager.
otter_pkg_install() {
    local pkg="$1"
    local pm
    pm="$(otter_detect_pkg_manager)"
    log_info "Installing '${pkg}' via ${pm}..."
    case "$pm" in
        apt)
            otter_run_privileged apt-get update
            otter_run_privileged apt-get install -y "$pkg"
            ;;
        dnf) otter_run_privileged dnf install -y "$pkg" ;;
        pacman) otter_run_privileged pacman -S --noconfirm "$pkg" ;;
        zypper) otter_run_privileged zypper install -y "$pkg" ;;
        *)
            log_err "Could not auto-install '${pkg}' (unsupported package manager). Install it manually and re-run."
            return 1
            ;;
    esac
}

# Hash a code-server password with argon2id (salted, memory-hard).
# code-server also accepts unsalted SHA-256, but that is trivially brute-forced, so it is not offered.
otter_hash_code_server_password() {
    local raw_pass="$1"
    otter_require_cmd argon2 "Install the 'argon2' package to hash the code-server password." || return 1
    local salt
    salt="$(otter_generate_passphrase | cut -c1-16)"
    printf '%s' "$raw_pass" | argon2 "$salt" -id -t 3 -m 16 -p 1 -e
}
