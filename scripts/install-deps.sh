#!/usr/bin/env bash
# Phase 1 dependency installer: downloads & SHA-256 verifies ttyd and cloudflared,
# and checks/installs tmux.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OTTER_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# shellcheck source=../lib/common.sh
source "${OTTER_ROOT}/lib/common.sh"

BIN_DIR="/usr/local/bin"
SKIP_TMUX=0
DRY_RUN=0

# Pinned default versions. Bump these together with PINNED_SHA256 below.
TTYD_VERSION="${OTTER_TTYD_VERSION:-1.7.7}"
CLOUDFLARED_VERSION="${OTTER_CLOUDFLARED_VERSION:-2026.12.0}"

# SHA-256 digests for pinned releases, recorded from upstream release metadata so a
# compromised download host cannot also swap the checksum. Key: <tool>-<version>-<arch>.
declare -A PINNED_SHA256=(
    ["ttyd-1.7.7-x86_64"]="8a217c968aba172e0dbf3f34447218dc015bc4d5e59bf51db2f2cd12b7be4f55"
    ["ttyd-1.7.7-aarch64"]="b38acadd89d1d396a0f5649aa52c539edbad07f4bc7348b27b4f4b7219dd4165"
    ["cloudflared-2026.12.0-amd64"]="55a73f40dfac9bee4a3bde83d8e8ff9364ba35816c4921adca949dc4fb9ba3ef"
    ["cloudflared-2026.12.0-arm64"]="113022beb797eb4bb1fa4a32f451aac7ea013dbfad1a55ee22b59c424bf2d373"
)

usage() {
    cat <<'EOF'
Usage: otter install [options]

Download and SHA-256 verify static ttyd & cloudflared binaries, and ensure tmux is present.

Options:
  --bin-dir <dir>                Target directory for binaries (default: /usr/local/bin)
  --ttyd-version <ver|latest>    ttyd release to install (default: pinned 1.7.7)
  --cloudflared-version <ver|latest>
                                 cloudflared release to install (default: pinned 2026.12.0)
  --skip-tmux                    Skip tmux check/installation
  --dry-run                      Print resolved URLs and actions without downloading/installing
  -h, --help                     Show this help message

Pinned versions are verified against checksums shipped with Otter. Other versions are
verified against the checksums published in the upstream release.
EOF
}

validate_version() {
    local label="$1"
    local version="$2"
    if [[ "$version" != "latest" && ! "$version" =~ ^[0-9A-Za-z][0-9A-Za-z._-]*$ ]]; then
        die "Invalid ${label} version '${version}'."
    fi
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --bin-dir)
                [[ $# -ge 2 ]] || die "--bin-dir requires a path"
                BIN_DIR="$2"
                shift 2
                ;;
            --ttyd-version)
                [[ $# -ge 2 ]] || die "--ttyd-version requires a value"
                TTYD_VERSION="$2"
                shift 2
                ;;
            --cloudflared-version)
                [[ $# -ge 2 ]] || die "--cloudflared-version requires a value"
                CLOUDFLARED_VERSION="$2"
                shift 2
                ;;
            --skip-tmux)
                SKIP_TMUX=1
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
                die "Unknown option: $1 (see 'otter install --help')"
                ;;
        esac
    done
}

install_binary_to_dir() {
    local src_file="$1"
    local dst_file="$2"

    mkdir -p "$(dirname "$dst_file")" 2>/dev/null || true
    if [[ -w "$(dirname "$dst_file")" ]]; then
        install -m 0755 "$src_file" "$dst_file"
    else
        otter_run_privileged install -m 0755 "$src_file" "$dst_file"
    fi
}

verify_sha256() {
    local file_path="$1"
    local expected_sum="$2"
    local label="$3"

    if [[ ! "$expected_sum" =~ ^[a-fA-F0-9]{64}$ ]]; then
        die "Invalid SHA-256 digest retrieved for ${label}: '${expected_sum}'"
    fi

    local actual_sum
    actual_sum="$(sha256sum "$file_path" | awk '{print $1}')"
    if [[ "${actual_sum,,}" != "${expected_sum,,}" ]]; then
        die "SHA-256 mismatch for ${label}! expected=${expected_sum} actual=${actual_sum}"
    fi
    log_ok "SHA-256 verified for ${label} (${actual_sum:0:12}...)"
}

install_ttyd() {
    local tmp_dir="$1"
    local asset="ttyd.${OTTER_TTYD_ARCH}"
    local base_url="https://github.com/tsl0922/ttyd/releases/download/${TTYD_VERSION}"
    if [[ "$TTYD_VERSION" == "latest" ]]; then
        base_url="https://github.com/tsl0922/ttyd/releases/latest/download"
    fi
    local bin_url="${base_url}/${asset}"
    local sums_url="${base_url}/SHA256SUMS"
    local dst="${BIN_DIR}/ttyd"
    local pinned="${PINNED_SHA256["ttyd-${TTYD_VERSION}-${OTTER_TTYD_ARCH}"]:-}"

    log_info "Resolving ttyd ${TTYD_VERSION} (${asset}) from ${bin_url}"
    if [[ "$DRY_RUN" -eq 1 ]]; then
        if [[ -n "$pinned" ]]; then
            log_info "[dry-run] Would verify ${asset} against pinned SHA-256 ${pinned:0:12}... and install to ${dst}"
        else
            log_info "[dry-run] Would fetch SHA256SUMS from ${sums_url}, verify ${asset}, and install to ${dst}"
        fi
        return 0
    fi

    local bin_tmp="${tmp_dir}/${asset}"
    local expected_sum="$pinned"
    if [[ -z "$expected_sum" ]]; then
        log_warn "No pinned checksum for ttyd ${TTYD_VERSION}; using upstream SHA256SUMS."
        local sums_file="${tmp_dir}/ttyd.SHA256SUMS"
        curl -fsSL "$sums_url" -o "$sums_file"
        expected_sum="$(awk -v target="$asset" '$2 == target {print $1; exit}' "$sums_file")"
        [[ -n "$expected_sum" ]] || die "Could not find SHA-256 checksum for '${asset}' in ttyd SHA256SUMS"
    fi

    log_info "Downloading ${asset}..."
    curl -fSL --progress-bar "$bin_url" -o "$bin_tmp"
    verify_sha256 "$bin_tmp" "$expected_sum" "$asset"
    install_binary_to_dir "$bin_tmp" "$dst"
    log_ok "Installed ${dst} ($("${dst}" --version 2>/dev/null || echo 'ok'))"
}

install_cloudflared() {
    local tmp_dir="$1"
    local asset="cloudflared-linux-${OTTER_CFD_ARCH}"
    local api_url="https://api.github.com/repos/cloudflare/cloudflared/releases/tags/${CLOUDFLARED_VERSION}"
    local bin_url="https://github.com/cloudflare/cloudflared/releases/download/${CLOUDFLARED_VERSION}/${asset}"
    if [[ "$CLOUDFLARED_VERSION" == "latest" ]]; then
        api_url="https://api.github.com/repos/cloudflare/cloudflared/releases/latest"
        bin_url="https://github.com/cloudflare/cloudflared/releases/latest/download/${asset}"
    fi
    local dst="${BIN_DIR}/cloudflared"
    local pinned="${PINNED_SHA256["cloudflared-${CLOUDFLARED_VERSION}-${OTTER_CFD_ARCH}"]:-}"

    log_info "Resolving cloudflared ${CLOUDFLARED_VERSION} (${asset}) from ${bin_url}"
    if [[ "$DRY_RUN" -eq 1 ]]; then
        if [[ -n "$pinned" ]]; then
            log_info "[dry-run] Would verify ${asset} against pinned SHA-256 ${pinned:0:12}... and install to ${dst}"
        else
            log_info "[dry-run] Would query ${api_url} for ${asset} SHA-256, verify download, and install to ${dst}"
        fi
        return 0
    fi

    local bin_tmp="${tmp_dir}/${asset}"
    local expected_sum="$pinned"
    if [[ -z "$expected_sum" ]]; then
        log_warn "No pinned checksum for cloudflared ${CLOUDFLARED_VERSION}; using upstream release metadata."
        local release_json="${tmp_dir}/cloudflared-release.json"
        curl -fsSL "$api_url" -o "$release_json"
        # Release body encodes newlines as literal \n in JSON; expand and extract "<asset>: <64-hex>".
        expected_sum="$(sed 's/\\n/\n/g' "$release_json" | awk -v target="${asset}:" '$1 == target {print $2; exit}' | tr -d '\r')"
        [[ -n "$expected_sum" ]] || die "Could not extract SHA-256 checksum for '${asset}' from cloudflared release metadata"
    fi

    log_info "Downloading ${asset}..."
    curl -fSL --progress-bar "$bin_url" -o "$bin_tmp"
    verify_sha256 "$bin_tmp" "$expected_sum" "$asset"
    install_binary_to_dir "$bin_tmp" "$dst"
    log_ok "Installed ${dst} ($("${dst}" --version 2>/dev/null | head -n 1 || echo 'ok'))"
}

ensure_tmux() {
    if [[ "$SKIP_TMUX" -eq 1 ]]; then
        return 0
    fi
    if command -v tmux >/dev/null 2>&1; then
        log_ok "tmux already installed ($(tmux -V))."
        return 0
    fi

    local pm
    pm="$(otter_detect_pkg_manager)"
    if [[ "$DRY_RUN" -eq 1 ]]; then
        log_info "[dry-run] tmux missing; would install via package manager (${pm})"
        return 0
    fi

    otter_pkg_install tmux || die "tmux is required. Install it manually and re-run."
    log_ok "Installed tmux ($(tmux -V))."
}

_INSTALL_TMP_DIR=""

_install_cleanup() {
    if [[ -n "$_INSTALL_TMP_DIR" && -d "$_INSTALL_TMP_DIR" ]]; then
        rm -rf "$_INSTALL_TMP_DIR"
    fi
}

main() {
    parse_args "$@"
    validate_version ttyd "$TTYD_VERSION"
    validate_version cloudflared "$CLOUDFLARED_VERSION"
    otter_detect_arch
    otter_require_cmds curl sha256sum awk sed install

    log_info "Detected architecture: ${OTTER_ARCH} (ttyd=${OTTER_TTYD_ARCH}, cloudflared=${OTTER_CFD_ARCH})"

    _INSTALL_TMP_DIR="$(mktemp -d)"
    trap _install_cleanup EXIT

    install_ttyd "$_INSTALL_TMP_DIR"
    install_cloudflared "$_INSTALL_TMP_DIR"
    ensure_tmux

    log_ok "Phase 1 dependencies ready. Run 'otter quick' to start an ephemeral terminal tunnel."
}

main "$@"
