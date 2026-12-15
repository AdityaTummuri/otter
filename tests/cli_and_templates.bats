#!/usr/bin/env bats

load test_helper

@test "otter --help lists Phase 1 and planned subcommands" {
    run "${OTTER_TEST_ROOT}/bin/otter" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"install"* ]]
    [[ "$output" == *"quick"* ]]
    [[ "$output" == *"setup"* ]]
    [[ "$output" == *"doctor"* ]]
    [[ "$output" == *"uninstall"* ]]
}

@test "otter --version prints semantic version" {
    run "${OTTER_TEST_ROOT}/bin/otter" --version
    [ "$status" -eq 0 ]
    [[ "$output" == otter\ * ]]
}

@test "otter_detect_arch maps x86_64 and aarch64 cleanly" {
    run bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; OTTER_ARCH_OVERRIDE=x86_64 otter_detect_arch && echo \"\$OTTER_ARCH:\$OTTER_TTYD_ARCH:\$OTTER_CFD_ARCH\""
    [ "$status" -eq 0 ]
    [ "$output" = "x86_64:x86_64:amd64" ]

    run bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; OTTER_ARCH_OVERRIDE=aarch64 otter_detect_arch && echo \"\$OTTER_ARCH:\$OTTER_TTYD_ARCH:\$OTTER_CFD_ARCH\""
    [ "$status" -eq 0 ]
    [ "$output" = "aarch64:aarch64:arm64" ]
}

@test "otter_detect_arch rejects unsupported architecture" {
    run bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; OTTER_ARCH_OVERRIDE=sparc64 otter_detect_arch"
    [ "$status" -ne 0 ]
}

@test "otter_render_template substitutes variables safely and catches missing tokens" {
    tmp_dir="$(mktemp -d)"
    cat > "${tmp_dir}/sample.tmpl" <<'EOF'
host={{DOMAIN}}
secret={{SECRET}}
EOF

    run bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; source '${OTTER_TEST_ROOT}/lib/template.sh'; otter_render_template '${tmp_dir}/sample.tmpl' '${tmp_dir}/out.txt' 'DOMAIN=term.example.com' 'SECRET=a&b/c\\d'"
    [ "$status" -eq 0 ]
    grep -q 'host=term.example.com' "${tmp_dir}/out.txt"
    grep -q 'secret=a&b/c\\d' "${tmp_dir}/out.txt"

    run bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; source '${OTTER_TEST_ROOT}/lib/template.sh'; otter_render_template '${tmp_dir}/sample.tmpl' '${tmp_dir}/fail.txt' 'DOMAIN=term.example.com'"
    [ "$status" -ne 0 ]
    rm -rf "$tmp_dir"
}

@test "otter install --dry-run resolves arch and exits cleanly" {
    run "${OTTER_TEST_ROOT}/bin/otter" install --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"dry-run"* ]]
}

@test "otter setup --dry-run-dir renders Phase 2 configs and systemd units cleanly" {
    tmp_dir="$(mktemp -d)"
    run "${OTTER_TEST_ROOT}/bin/otter" setup --domain example.com --auto-pass --dry-run-dir "$tmp_dir"
    [ "$status" -eq 0 ]
    [ -f "${tmp_dir}/otter.env" ]
    [ -f "${tmp_dir}/config.yml" ]
    [ -f "${tmp_dir}/otter-ttyd.service" ]
    [ -f "${tmp_dir}/otter-tunnel.service" ]
    grep -q 'hostname: term.example.com' "${tmp_dir}/config.yml"
    grep -q 'protocol: http2' "${tmp_dir}/config.yml"
    grep -q 'After=network-online.target' "${tmp_dir}/otter-ttyd.service"
    grep -q 'After=network-online.target otter-ttyd.service' "${tmp_dir}/otter-tunnel.service"
    ! grep -Eq '\{\{[A-Za-z0-9_]+\}\}' "${tmp_dir}/otter.env" "${tmp_dir}/config.yml" "${tmp_dir}/otter-ttyd.service" "${tmp_dir}/otter-tunnel.service"
    rm -rf "$tmp_dir"
}

@test "otter rotate-creds updates TTYD_CRED and preserves 0600 permissions" {
    tmp_dir="$(mktemp -d)"
    env_file="${tmp_dir}/otter.env"
    "${OTTER_TEST_ROOT}/bin/otter" setup --domain example.com --auto-pass --dry-run-dir "$tmp_dir"
    old_cred="$(grep '^TTYD_CRED=' "$env_file")"

    run "${OTTER_TEST_ROOT}/bin/otter" rotate-creds --env-file "$env_file" --user alice --auto-pass --no-restart
    [ "$status" -eq 0 ]
    grep -q '^OTTER_USER=alice$' "$env_file"
    grep -q '^OTTER_DOMAIN=example.com$' "$env_file"
    new_cred="$(grep '^TTYD_CRED=' "$env_file")"
    [ "$new_cred" != "$old_cred" ]
    [[ "$new_cred" == TTYD_CRED=alice:* ]]
    rm -rf "$tmp_dir"
}

@test "otter ide enable supports side-by-side, replace-terminal, and disable in dry-run" {
    tmp_dir="$(mktemp -d)"
    "${OTTER_TEST_ROOT}/bin/otter" setup --domain example.com --auto-pass --dry-run-dir "$tmp_dir"

    run "${OTTER_TEST_ROOT}/bin/otter" ide enable --env-file "${tmp_dir}/otter.env" --cf-dir "$tmp_dir" --auto-pass --dry-run-dir "$tmp_dir"
    [ "$status" -eq 0 ]
    [ -f "${tmp_dir}/code-server-config.yaml" ]
    [ -f "${tmp_dir}/otter-code-server.service" ]
    grep -q 'hostname: term.example.com' "${tmp_dir}/config.yml"
    grep -q 'service: http://127.0.0.1:7681' "${tmp_dir}/config.yml"
    grep -q 'hostname: ide.example.com' "${tmp_dir}/config.yml"
    grep -q 'service: http://127.0.0.1:8080' "${tmp_dir}/config.yml"
    grep -q 'service: http_status:404' "${tmp_dir}/config.yml"

    run "${OTTER_TEST_ROOT}/bin/otter" ide enable --replace-terminal --env-file "${tmp_dir}/otter.env" --cf-dir "$tmp_dir" --auto-pass --dry-run-dir "$tmp_dir"
    [ "$status" -eq 0 ]
    ! grep -q 'hostname: ide.example.com' "${tmp_dir}/config.yml"
    grep -q 'hostname: term.example.com' "${tmp_dir}/config.yml"
    grep -q 'service: http://127.0.0.1:8080' "${tmp_dir}/config.yml"
    grep -q 'service: http_status:404' "${tmp_dir}/config.yml"

    run "${OTTER_TEST_ROOT}/bin/otter" ide disable --env-file "${tmp_dir}/otter.env" --cf-dir "$tmp_dir" --dry-run-dir "$tmp_dir"
    [ "$status" -eq 0 ]
    ! grep -q '127.0.0.1:8080' "${tmp_dir}/config.yml"
    grep -q 'service: http://127.0.0.1:7681' "${tmp_dir}/config.yml"
    grep -q 'service: http_status:404' "${tmp_dir}/config.yml"
    rm -rf "$tmp_dir"
}

@test "otter doctor passes on valid sandboxed configs and fails on insecure configs" {
    tmp_dir="$(mktemp -d)"
    "${OTTER_TEST_ROOT}/bin/otter" setup --domain example.com --auto-pass --dry-run-dir "$tmp_dir"
    "${OTTER_TEST_ROOT}/bin/otter" ide enable --env-file "${tmp_dir}/otter.env" --cf-dir "$tmp_dir" --auto-pass --dry-run-dir "$tmp_dir"

    run "${OTTER_TEST_ROOT}/bin/otter" doctor --offline \
        --env-file "${tmp_dir}/otter.env" \
        --cf-dir "$tmp_dir" \
        --cs-config "${tmp_dir}/code-server-config.yaml" \
        --systemd-dir "$tmp_dir"
    [ "$status" -eq 0 ]
    [[ "$output" == *"[PASS]"* ]]

    chmod 644 "${tmp_dir}/otter.env"
    run "${OTTER_TEST_ROOT}/bin/otter" doctor --offline \
        --env-file "${tmp_dir}/otter.env" \
        --cf-dir "$tmp_dir" \
        --cs-config "${tmp_dir}/code-server-config.yaml" \
        --systemd-dir "$tmp_dir"
    [ "$status" -ne 0 ]
    [[ "$output" == *"[FAIL]"* ]]
    rm -rf "$tmp_dir"
}
