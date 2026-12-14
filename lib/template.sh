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
