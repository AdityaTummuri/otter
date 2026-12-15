#!/usr/bin/env bats

load test_helper

@test "otter_check_loopback_only passes when port 7681 is bound to 127.0.0.1 only" {
    sample_ss=$'Netid State  Recv-Q Send-Q Local Address:Port Peer Address:Port\ntcp   LISTEN 0      128    127.0.0.1:7681     0.0.0.0:*'
    run bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; source '${OTTER_TEST_ROOT}/lib/checks.sh'; otter_check_loopback_only 7681 --require-listening \"\$1\"" -- "$sample_ss"
    [ "$status" -eq 0 ]
}

@test "otter_check_loopback_only fails when port 7681 is bound to 0.0.0.0" {
    sample_ss=$'Netid State  Recv-Q Send-Q Local Address:Port Peer Address:Port\ntcp   LISTEN 0      128    0.0.0.0:7681       0.0.0.0:*'
    run bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; source '${OTTER_TEST_ROOT}/lib/checks.sh'; otter_check_loopback_only 7681 --require-listening \"\$1\"" -- "$sample_ss"
    [ "$status" -ne 0 ]
}

@test "otter_check_loopback_only fails when port 8080 is bound to wildcard [::]" {
    sample_ss=$'Netid State  Recv-Q Send-Q Local Address:Port Peer Address:Port\ntcp   LISTEN 0      128    [::]:8080          [::]:*'
    run bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; source '${OTTER_TEST_ROOT}/lib/checks.sh'; otter_check_loopback_only 8080 --require-listening \"\$1\"" -- "$sample_ss"
    [ "$status" -ne 0 ]
}

@test "otter_check_loopback_only fails on interface-scoped non-loopback address" {
    sample_ss=$'Netid State  Recv-Q Send-Q Local Address:Port Peer Address:Port\ntcp   LISTEN 0      128    100.114.246.65%tailscale0:7681 0.0.0.0:*'
    run bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; source '${OTTER_TEST_ROOT}/lib/checks.sh'; otter_check_loopback_only 7681 --require-listening \"\$1\"" -- "$sample_ss"
    [ "$status" -ne 0 ]
}

@test "otter quick rejects invalid protocol and invalid port" {
    run "${OTTER_TEST_ROOT}/bin/otter" quick --protocol invalidproto
    [ "$status" -ne 0 ]

    run "${OTTER_TEST_ROOT}/bin/otter" quick --port 80
    [ "$status" -ne 0 ]
}

@test "tmux.conf enables mouse, escape-time 0, and history-limit" {
    grep -Eq '^set -g mouse on' "${OTTER_TEST_ROOT}/templates/tmux.conf"
    grep -Eq '^set -sg escape-time 0' "${OTTER_TEST_ROOT}/templates/tmux.conf"
    grep -Eq '^set -g history-limit 10000' "${OTTER_TEST_ROOT}/templates/tmux.conf"
}

@test "Phase 2 dry-run enforces 127.0.0.1, catch-all 404, 0600 env, and ProtectProc=invisible" {
    tmp_dir="$(mktemp -d)"
    run "${OTTER_TEST_ROOT}/bin/otter" setup --domain example.com --auto-pass --dry-run-dir "$tmp_dir"
    [ "$status" -eq 0 ]

    grep -q 'service: http://127.0.0.1:7681' "${tmp_dir}/config.yml"
    grep -q 'service: http_status:404' "${tmp_dir}/config.yml"
    grep -q 'ProtectProc=invisible' "${tmp_dir}/otter-ttyd.service"
    grep -q '\-i 127.0.0.1' "${tmp_dir}/otter-ttyd.service"

    run bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; source '${OTTER_TEST_ROOT}/lib/checks.sh'; otter_check_file_mode '${tmp_dir}/otter.env' 600"
    [ "$status" -eq 0 ]

    chmod 644 "${tmp_dir}/otter.env"
    run bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; source '${OTTER_TEST_ROOT}/lib/checks.sh'; otter_check_file_mode '${tmp_dir}/otter.env' 600"
    [ "$status" -ne 0 ]
    rm -rf "$tmp_dir"
}

@test "otter setup rejects invalid domain" {
    run "${OTTER_TEST_ROOT}/bin/otter" setup --domain "not_a_domain" --dry-run
    [ "$status" -ne 0 ]
}

@test "code-server config binds 127.0.0.1:8080, hashes password, and uses mode 0600" {
    tmp_dir="$(mktemp -d)"
    run "${OTTER_TEST_ROOT}/scripts/install-code-server.sh" --auto-pass --dry-run-dir "$tmp_dir"
    [ "$status" -eq 0 ]
    grep -q 'bind-addr: 127.0.0.1:8080' "${tmp_dir}/code-server-config.yaml"
    grep -q 'auth: password' "${tmp_dir}/code-server-config.yaml"
    grep -Eq 'hashed-password: ".+"' "${tmp_dir}/code-server-config.yaml"
    ! grep -q '^password:' "${tmp_dir}/code-server-config.yaml"
    run bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; source '${OTTER_TEST_ROOT}/lib/checks.sh'; otter_check_file_mode '${tmp_dir}/code-server-config.yaml' 600"
    [ "$status" -eq 0 ]
    rm -rf "$tmp_dir"
}

@test "otter doctor fails when catch-all 404 or 127.0.0.1 bind is violated" {
    tmp_dir="$(mktemp -d)"
    "${OTTER_TEST_ROOT}/bin/otter" setup --domain example.com --auto-pass --dry-run-dir "$tmp_dir"
    cat > "${tmp_dir}/config.yml" <<'EOF'
tunnel: otter
protocol: http2
ingress:
  - hostname: term.example.com
    service: http://127.0.0.1:7681
EOF
    chmod 600 "${tmp_dir}/config.yml"

    run "${OTTER_TEST_ROOT}/bin/otter" doctor --offline \
        --env-file "${tmp_dir}/otter.env" \
        --cf-dir "$tmp_dir" \
        --cs-config "${tmp_dir}/missing.yaml" \
        --systemd-dir "$tmp_dir"
    [ "$status" -ne 0 ]
    [[ "$output" == *"missing catch-all"* ]]
    rm -rf "$tmp_dir"
}
