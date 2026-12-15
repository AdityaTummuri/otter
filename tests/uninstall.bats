#!/usr/bin/env bats

load test_helper

setup_sandbox() {
    SANDBOX="$(mktemp -d)"
    mkdir -p "${SANDBOX}/systemd" "${SANDBOX}/cf" "${SANDBOX}/cs" "${SANDBOX}/bin"
    "${OTTER_TEST_ROOT}/bin/otter" setup --domain example.com --auto-pass --dry-run-dir "$SANDBOX"
    "${OTTER_TEST_ROOT}/bin/otter" ide enable --env-file "${SANDBOX}/otter.env" --cf-dir "$SANDBOX" --auto-pass --dry-run-dir "$SANDBOX"
    mv "${SANDBOX}/config.yml" "${SANDBOX}/cf/config.yml"
    mv "${SANDBOX}/code-server-config.yaml" "${SANDBOX}/cs/config.yaml"
    mv "${SANDBOX}/otter-ttyd.service" "${SANDBOX}/systemd/"
    mv "${SANDBOX}/otter-tunnel.service" "${SANDBOX}/systemd/"
    mv "${SANDBOX}/otter-code-server.service" "${SANDBOX}/systemd/"
    printf '#!/bin/sh\n' > "${SANDBOX}/bin/ttyd"
    printf '#!/bin/sh\n' > "${SANDBOX}/bin/cloudflared"
    printf '#!/bin/sh\n' > "${SANDBOX}/bin/code-server"
    chmod +x "${SANDBOX}/bin/ttyd" "${SANDBOX}/bin/cloudflared" "${SANDBOX}/bin/code-server"
}

teardown() {
    if [[ -n "${SANDBOX:-}" && -d "$SANDBOX" ]]; then
        rm -rf "$SANDBOX"
    fi
}

@test "otter uninstall --dry-run leaves sandbox files intact" {
    setup_sandbox
    run "${OTTER_TEST_ROOT}/bin/otter" uninstall --dry-run --skip-systemctl \
        --env-file "${SANDBOX}/otter.env" \
        --systemd-dir "${SANDBOX}/systemd" \
        --cf-dir "${SANDBOX}/cf" \
        --cs-config "${SANDBOX}/cs/config.yaml" \
        --bin-dir "${SANDBOX}/bin" \
        --remove-binaries --remove-code-server
    [ "$status" -eq 0 ]
    [ -f "${SANDBOX}/otter.env" ]
    [ -f "${SANDBOX}/cf/config.yml" ]
    [ -f "${SANDBOX}/systemd/otter-ttyd.service" ]
}

@test "otter uninstall removes units, env, and configs while preserving binaries by default" {
    setup_sandbox
    run "${OTTER_TEST_ROOT}/bin/otter" uninstall --yes --skip-systemctl \
        --env-file "${SANDBOX}/otter.env" \
        --systemd-dir "${SANDBOX}/systemd" \
        --cf-dir "${SANDBOX}/cf" \
        --cs-config "${SANDBOX}/cs/config.yaml" \
        --bin-dir "${SANDBOX}/bin"
    [ "$status" -eq 0 ]
    [ ! -e "${SANDBOX}/otter.env" ]
    [ ! -e "${SANDBOX}/cf/config.yml" ]
    [ ! -e "${SANDBOX}/systemd/otter-ttyd.service" ]
    [ ! -e "${SANDBOX}/systemd/otter-tunnel.service" ]
    [ ! -e "${SANDBOX}/systemd/otter-code-server.service" ]
    [ -f "${SANDBOX}/bin/ttyd" ]
    [ -f "${SANDBOX}/bin/cloudflared" ]
}

@test "otter uninstall with --remove-binaries --remove-code-server is clean and idempotent" {
    setup_sandbox
    run "${OTTER_TEST_ROOT}/bin/otter" uninstall --yes --skip-systemctl \
        --env-file "${SANDBOX}/otter.env" \
        --systemd-dir "${SANDBOX}/systemd" \
        --cf-dir "${SANDBOX}/cf" \
        --cs-config "${SANDBOX}/cs/config.yaml" \
        --bin-dir "${SANDBOX}/bin" \
        --remove-binaries --remove-code-server
    [ "$status" -eq 0 ]
    [ ! -e "${SANDBOX}/cs/config.yaml" ]
    [ ! -e "${SANDBOX}/bin/ttyd" ]
    [ ! -e "${SANDBOX}/bin/cloudflared" ]
    [ ! -e "${SANDBOX}/bin/code-server" ]

    # Second run must succeed idempotently
    run "${OTTER_TEST_ROOT}/bin/otter" uninstall --yes --skip-systemctl \
        --env-file "${SANDBOX}/otter.env" \
        --systemd-dir "${SANDBOX}/systemd" \
        --cf-dir "${SANDBOX}/cf" \
        --cs-config "${SANDBOX}/cs/config.yaml" \
        --bin-dir "${SANDBOX}/bin" \
        --remove-binaries --remove-code-server
    [ "$status" -eq 0 ]
}
