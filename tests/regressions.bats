#!/usr/bin/env bats

load test_helper

setup() {
    tmp_dir="$(mktemp -d)"
    # Fail loudly if any code path tries to escalate privileges during tests.
    mkdir -p "${tmp_dir}/stubs"
    printf '#!/bin/sh\necho "sudo must not be called" >&2\nexit 99\n' >"${tmp_dir}/stubs/sudo"
    chmod +x "${tmp_dir}/stubs/sudo"
}

teardown() {
    rm -rf "$tmp_dir"
}

@test "otter_install_file keeps an existing 0700 parent directory at 0700" {
    mkdir -p "${tmp_dir}/cf"
    chmod 700 "${tmp_dir}/cf"
    echo "x" >"${tmp_dir}/src"

    run env PATH="${tmp_dir}/stubs:${PATH}" bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; otter_install_file '${tmp_dir}/src' '${tmp_dir}/cf/config.yml' 0600 \"\$(id -un):\$(id -gn)\""
    [ "$status" -eq 0 ]
    [ "$(stat -c '%a' "${tmp_dir}/cf")" = "700" ]
    [ "$(stat -c '%a' "${tmp_dir}/cf/config.yml")" = "600" ]
}

@test "otter_install_file creates a missing user-owned parent dir without sudo" {
    echo "x" >"${tmp_dir}/src"

    run env PATH="${tmp_dir}/stubs:${PATH}" bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; otter_install_file '${tmp_dir}/src' '${tmp_dir}/home/.config/code-server/config.yaml' 0600 \"\$(id -un):\$(id -gn)\""
    [ "$status" -eq 0 ]
    [ "$(stat -c '%U' "${tmp_dir}/home/.config/code-server")" = "$(id -un)" ]
    [ "$(stat -c '%a' "${tmp_dir}/home/.config/code-server/config.yaml")" = "600" ]
}

@test "otter_prompt_credentials rejects passphrases systemd would mangle" {
    run bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; otter_prompt_credentials otter alice 0" <<<$'pa\\ss\npa\\ss'
    [ "$status" -ne 0 ]

    run bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; otter_prompt_credentials otter alice 0" <<<$'trailing \ntrailing '
    [ "$status" -ne 0 ]

    run bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; otter_prompt_credentials otter alice 0 && printf '%s' \"\$OTTER_CRED_PASS\"" <<<$'a&b"c$d\na&b"c$d'
    [ "$status" -eq 0 ]
    [[ "$output" == *'a&b"c$d' ]]
}

@test "otter rotate-creds writes the passphrase verbatim" {
    "${OTTER_TEST_ROOT}/bin/otter" setup --domain example.com --auto-pass --dry-run-dir "$tmp_dir"

    run "${OTTER_TEST_ROOT}/bin/otter" rotate-creds --user bob --env-file "${tmp_dir}/otter.env" --no-restart <<<$'x&y"z%t\nx&y"z%t'
    [ "$status" -eq 0 ]
    grep -Fxq 'TTYD_CRED=bob:x&y"z%t' "${tmp_dir}/otter.env"
}

@test "Phase 2 ttyd unit scrubs TTYD_CRED from the terminal shell environment" {
    run "${OTTER_TEST_ROOT}/bin/otter" setup --domain example.com --auto-pass --dry-run-dir "$tmp_dir"
    [ "$status" -eq 0 ]
    grep -Eq 'ExecStart=.* -c \$\{TTYD_CRED\} .*env -u TTYD_CRED .*tmux' "${tmp_dir}/otter-ttyd.service"
}

@test "otter doctor ignores unrelated 0.0.0.0:8080 when code-server is not configured" {
    mkdir -p "${tmp_dir}/sd" "${tmp_dir}/cf"
    ss_fixture=$'Netid State Recv-Q Send-Q Local Peer\ntcp LISTEN 0 128 127.0.0.1:7681 0.0.0.0:*\ntcp LISTEN 0 128 0.0.0.0:8080 0.0.0.0:*'

    run env OTTER_SS_FIXTURE="$ss_fixture" "${OTTER_TEST_ROOT}/bin/otter" doctor --offline \
        --env-file "${tmp_dir}/missing.env" --systemd-dir "${tmp_dir}/sd" \
        --cf-dir "${tmp_dir}/cf" --cs-config "${tmp_dir}/missing.yaml"
    [ "$status" -eq 0 ]
    [[ "$output" != *"Port 8080"* ]]
}

@test "otter doctor audits the configured code-server port, not a hardcoded 8080" {
    mkdir -p "${tmp_dir}/sd" "${tmp_dir}/cf"
    printf 'bind-addr: 127.0.0.1:9090\nauth: password\nhashed-password: "x"\n' >"${tmp_dir}/cs.yaml"
    chmod 600 "${tmp_dir}/cs.yaml"
    ss_fixture=$'Netid State Recv-Q Send-Q Local Peer\ntcp LISTEN 0 128 127.0.0.1:7681 0.0.0.0:*\ntcp LISTEN 0 128 0.0.0.0:9090 0.0.0.0:*'

    run env OTTER_SS_FIXTURE="$ss_fixture" "${OTTER_TEST_ROOT}/bin/otter" doctor --offline \
        --env-file "${tmp_dir}/missing.env" --systemd-dir "${tmp_dir}/sd" \
        --cf-dir "${tmp_dir}/cf" --cs-config "${tmp_dir}/cs.yaml"
    [ "$status" -ne 0 ]
    [[ "$output" == *"[FAIL] Port 9090"* ]]
}
