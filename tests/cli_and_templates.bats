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
