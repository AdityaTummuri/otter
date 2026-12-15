#!/usr/bin/env bash
# Safe {{VAR}} template substitution engine without shell eval.

# Usage: otter_render_template <template_path> <output_path> [KEY=VALUE ...]
otter_render_template() {
    local template_path="$1"
    local output_path="$2"
    shift 2

    if [[ ! -f "$template_path" ]]; then
        log_err "Template file not found: ${template_path}"
        return 1
    fi

    local content
    content="$(cat "$template_path")"
    # Preserve trailing newline awareness by ensuring file contents are captured cleanly.
    local pair key value token
    for pair in "$@"; do
        if [[ "$pair" != *=* ]]; then
            log_err "Invalid template argument '${pair}' (expected KEY=VALUE)"
            return 1
        fi
        key="${pair%%=*}"
        value="${pair#*=}"
        if [[ ! "$key" =~ ^[A-Za-z0-9_]+$ ]]; then
            log_err "Invalid template variable name: '${key}'"
            return 1
        fi
        token="{{${key}}}"
        content="${content//"$token"/"$value"}"
    done

    # Fail if any unreplaced {{TOKEN}} remains.
    local remaining
    if remaining="$(printf '%s\n' "$content" | grep -Eo '\{\{[A-Za-z0-9_]+\}\}' | sort -u || true)" && [[ -n "$remaining" ]]; then
        log_err "Unreplaced template placeholder(s) in ${template_path}: $(printf '%s' "$remaining" | tr '\n' ' ')"
        return 1
    fi

    local out_dir
    out_dir="$(dirname "$output_path")"
    mkdir -p "$out_dir"

    printf '%s\n' "$content" > "$output_path"
}

# Build cloudflared ingress YAML lines for Phase 2 (off) and Phase 3 (side-by-side / replace).
# Usage: otter_build_ingress_rules <domain> <ttyd_port> [off|side-by-side|replace] [ide_port]
otter_build_ingress_rules() {
    local domain="$1"
    local ttyd_port="$2"
    local ide_mode="${3:-off}"
    local ide_port="${4:-8080}"

    case "$ide_mode" in
        off)
            printf '  - hostname: term.%s\n    service: http://127.0.0.1:%s' "$domain" "$ttyd_port"
            ;;
        side-by-side)
            printf '  - hostname: term.%s\n    service: http://127.0.0.1:%s\n  - hostname: ide.%s\n    service: http://127.0.0.1:%s' \
                "$domain" "$ttyd_port" "$domain" "$ide_port"
            ;;
        replace)
            printf '  - hostname: term.%s\n    service: http://127.0.0.1:%s' "$domain" "$ide_port"
            ;;
        *)
            log_err "Unknown ingress IDE mode: ${ide_mode}"
            return 1
            ;;
    esac
}
