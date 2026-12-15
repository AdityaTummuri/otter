#!/usr/bin/env bats
# Operational commands (up/down/status/logs/rotate-creds/ide) against fake systemctl/journalctl/sudo.

load test_helper

setup() {
    tmp_dir="$(mktemp -d)"
    stubs="${tmp_dir}/stubs"
    units_dir="${tmp_dir}/units"
    calls="${tmp_dir}/calls.log"
    mkdir -p "$stubs" "$units_dir"
    : >"$calls"

    # sudo: run the command unprivileged (dropping `install -o/-g`, which needs root).
    cat >"${stubs}/sudo" <<'EOF'
#!/bin/bash
if [[ "$1" == "install" ]]; then
    args=()
    skip=0
    for a in "$@"; do
        if ((skip)); then skip=0; continue; fi
        case "$a" in -o | -g) skip=1 ;; *) args+=("$a") ;; esac
    done
    set -- "${args[@]}"
fi
exec "$@"
EOF

    # systemctl: record every call; `is-enabled` succeeds only for units in $FAKE_ENABLED.
    cat >"${stubs}/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >>"$FAKE_CALLS"
args=()
for a in "$@"; do [[ "$a" == --* ]] || args+=("$a"); done
case "${args[0]}" in
    is-enabled) [[ " ${FAKE_ENABLED:-} " == *" ${args[1]} "* ]] ;;
    is-active) exit 3 ;;
    *) exit 0 ;;
esac
EOF
    printf '#!/bin/sh\necho "journalctl $*" >>"$FAKE_CALLS"\n' >"${stubs}/journalctl"
    chmod +x "${stubs}"/*

    export PATH="${stubs}:${PATH}"
    export FAKE_CALLS="$calls"
    export OTTER_SYSTEMD_DIR="$units_dir"
}

teardown() {
    rm -rf "$tmp_dir"
}

install_units() {
    local u
    for u in "$@"; do
        printf '[Service]\nExecStart=/bin/true\n' >"${units_dir}/${u}"
    done
}

@test "otter up fails cleanly when no units are installed" {
    run "${OTTER_TEST_ROOT}/bin/otter" up
    [ "$status" -ne 0 ]
    [[ "$output" == *"otter setup"* ]]
}

@test "otter up starts only enabled units (skips disabled code-server)" {
    install_units otter-ttyd.service otter-tunnel.service otter-code-server.service
    FAKE_ENABLED="otter-ttyd.service otter-tunnel.service" run "${OTTER_TEST_ROOT}/bin/otter" up
    [ "$status" -eq 0 ]
    grep -qx 'systemctl start otter-ttyd.service otter-tunnel.service' "$calls"
    ! grep -q 'start.*otter-code-server' "$calls"
}

@test "otter down stops installed units with the tunnel first" {
    install_units otter-ttyd.service otter-tunnel.service
    run "${OTTER_TEST_ROOT}/bin/otter" down
    [ "$status" -eq 0 ]
    grep -qx 'systemctl stop otter-tunnel.service otter-ttyd.service' "$calls"
}

@test "otter status reports the configured ttyd port from otter.env" {
    install_units otter-ttyd.service otter-tunnel.service
    printf 'OTTER_PORT=7690\n' >"${tmp_dir}/otter.env"
    chmod 600 "${tmp_dir}/otter.env"
    printf '#!/bin/sh\nprintf "Netid State Recv-Q Send-Q Local Peer\\ntcp LISTEN 0 128 0.0.0.0:7690 0.0.0.0:*\\n"\n' >"${stubs}/ss"
    chmod +x "${stubs}/ss"

    OTTER_ENV_FILE="${tmp_dir}/otter.env" run "${OTTER_TEST_ROOT}/bin/otter" status
    [[ "$output" == *"port 7690 is bound to non-loopback"* ]]
    [[ "$output" == *"permissions verified (0600)"* ]]
}

@test "otter logs passes units, line count, and follow flag to journalctl" {
    install_units otter-ttyd.service otter-tunnel.service
    run "${OTTER_TEST_ROOT}/bin/otter" logs -n 25 --no-follow
    [ "$status" -eq 0 ]
    grep -qx 'journalctl -n 25 -u otter-ttyd.service -u otter-tunnel.service' "$calls"

    : >"$calls"
    run "${OTTER_TEST_ROOT}/bin/otter" logs
    grep -qx 'journalctl -n 100 -u otter-ttyd.service -u otter-tunnel.service -f' "$calls"
}

@test "otter rotate-creds enables Basic Auth on a --no-basic-auth unit and reloads systemd" {
    "${OTTER_TEST_ROOT}/bin/otter" setup --domain example.com --no-basic-auth --dry-run-dir "$tmp_dir"
    cp "${tmp_dir}/otter-ttyd.service" "${units_dir}/otter-ttyd.service"
    ! grep -q 'TTYD_CRED' "${units_dir}/otter-ttyd.service"

    run "${OTTER_TEST_ROOT}/bin/otter" rotate-creds --user bob --auto-pass --env-file "${tmp_dir}/otter.env" --systemd-dir "$units_dir"
    [ "$status" -eq 0 ]
    grep -Eq 'ExecStart=.* -W -c \$\{TTYD_CRED\} .*env -u TTYD_CRED .*tmux' "${units_dir}/otter-ttyd.service"
    grep -qx 'systemctl daemon-reload' "$calls"
    grep -qx 'systemctl restart otter-ttyd.service' "$calls"

    # A second rotation must leave the unit untouched and skip daemon-reload.
    cp "${units_dir}/otter-ttyd.service" "${tmp_dir}/unit.before"
    : >"$calls"
    run "${OTTER_TEST_ROOT}/bin/otter" rotate-creds --user bob --auto-pass --env-file "${tmp_dir}/otter.env" --systemd-dir "$units_dir"
    [ "$status" -eq 0 ]
    cmp -s "${tmp_dir}/unit.before" "${units_dir}/otter-ttyd.service"
    ! grep -q 'daemon-reload' "$calls"
}

@test "otter ide enable --replace-terminal disables ttyd; side-by-side re-enables it" {
    "${OTTER_TEST_ROOT}/bin/otter" setup --domain example.com --auto-pass --cf-dir "${tmp_dir}/cf" --dry-run-dir "$tmp_dir"
    mkdir -p "${tmp_dir}/cf"
    cp "${tmp_dir}/config.yml" "${tmp_dir}/cf/config.yml"
    install_units otter-ttyd.service otter-tunnel.service
    printf '#!/bin/sh\nexit 0\n' >"${stubs}/code-server"
    printf '#!/bin/sh\necho "\\$argon2id\\$fake"\n' >"${stubs}/argon2"
    # code-server "listening" on loopback, and no real network probe of ide.example.com.
    printf '#!/bin/sh\nprintf "Netid State Recv-Q Send-Q Local Peer\\ntcp LISTEN 0 128 127.0.0.1:8080 0.0.0.0:*\\n"\n' >"${stubs}/ss"
    printf '#!/bin/sh\nexit 6\n' >"${stubs}/curl"
    chmod +x "${stubs}"/*
    local -a common=(--auto-pass --skip-install --skip-dns --env-file "${tmp_dir}/otter.env"
        --cf-dir "${tmp_dir}/cf" --cs-config "${tmp_dir}/cs/config.yaml" --systemd-dir "$units_dir")

    run "${OTTER_TEST_ROOT}/bin/otter" ide enable --replace-terminal "${common[@]}"
    [ "$status" -eq 0 ]
    grep -qx 'systemctl disable --now otter-ttyd.service' "$calls"
    grep -q 'hostname: term.example.com' "${tmp_dir}/cf/config.yml"
    grep -q 'service: http://127.0.0.1:8080' "${tmp_dir}/cf/config.yml"
    [ -f "${tmp_dir}/cs/config.yaml" ]
    [ -f "${units_dir}/otter-code-server.service" ]

    : >"$calls"
    run "${OTTER_TEST_ROOT}/bin/otter" ide enable "${common[@]}"
    [ "$status" -eq 0 ]
    grep -qx 'systemctl enable --now otter-ttyd.service' "$calls"
    grep -q 'hostname: ide.example.com' "${tmp_dir}/cf/config.yml"
}

@test "otter install --dry-run uses pinned checksums by default and upstream ones when overridden" {
    run "${OTTER_TEST_ROOT}/bin/otter" install --dry-run --skip-tmux
    [ "$status" -eq 0 ]
    [[ "$output" == *"releases/download/1.7.7/"* ]]
    [[ "$output" == *"pinned SHA-256"* ]]

    run "${OTTER_TEST_ROOT}/bin/otter" install --dry-run --skip-tmux --ttyd-version 1.7.6
    [ "$status" -eq 0 ]
    [[ "$output" == *"Would fetch SHA256SUMS"* ]]

    run "${OTTER_TEST_ROOT}/bin/otter" install --dry-run --ttyd-version '1.7;rm -rf /'
    [ "$status" -ne 0 ]
}

@test "tunnel unit and quick mode disable cloudflared self-update" {
    run "${OTTER_TEST_ROOT}/bin/otter" setup --domain example.com --auto-pass --dry-run-dir "$tmp_dir"
    [ "$status" -eq 0 ]
    grep -q 'tunnel --no-autoupdate --config' "${tmp_dir}/otter-tunnel.service"
    grep -q 'cloudflared tunnel --no-autoupdate --url' "${OTTER_TEST_ROOT}/bin/otter"
}

@test "otter doctor reports UDP/7844 status from tunnel logs" {
    mkdir -p "${tmp_dir}/cf"
    printf 'tunnel: otter\nprotocol: quic\ningress:\n  - service: http_status:404\n' >"${tmp_dir}/cf/config.yml"
    chmod 600 "${tmp_dir}/cf/config.yml"
    local blocked='precheck component="UDP Connectivity" details="timeout" status=fail target=region1.v2.argotunnel.com'
    local ok='precheck component="UDP Connectivity" details="QUIC connection successful" status=pass target=region1.v2.argotunnel.com
Registered tunnel connection connIndex=0 protocol=quic'
    local -a args=(doctor --offline --env-file "${tmp_dir}/none" --systemd-dir "$units_dir" --cf-dir "${tmp_dir}/cf" --cs-config "${tmp_dir}/none")

    OTTER_SS_FIXTURE=x OTTER_JOURNAL_FIXTURE="$blocked" run "${OTTER_TEST_ROOT}/bin/otter" "${args[@]}"
    [ "$status" -ne 0 ]
    [[ "$output" == *"[FAIL] UDP/7844 (QUIC) is blocked but 'protocol: quic'"* ]]

    OTTER_SS_FIXTURE=x OTTER_JOURNAL_FIXTURE="$ok" run "${OTTER_TEST_ROOT}/bin/otter" "${args[@]}"
    [[ "$output" == *"[PASS] UDP/7844 (QUIC) reachable"* ]]
    [[ "$output" == *"protocol=quic"* ]]
}

@test "otter doctor flags a weak SHA-256 code-server hash" {
    printf 'bind-addr: 127.0.0.1:8080\nauth: password\nhashed-password: "%s"\n' "$(printf x | sha256sum | cut -d' ' -f1)" >"${tmp_dir}/cs.yaml"
    chmod 600 "${tmp_dir}/cs.yaml"
    OTTER_SS_FIXTURE=x run "${OTTER_TEST_ROOT}/bin/otter" doctor --offline --env-file "${tmp_dir}/none" \
        --systemd-dir "$units_dir" --cf-dir "${tmp_dir}/cf" --cs-config "${tmp_dir}/cs.yaml"
    [[ "$output" == *"weak unsalted SHA-256"* ]]
}
