#!/usr/bin/env bash
# Lightweight fallback test runner when `bats` is not installed locally.
set -euo pipefail

OTTER_TEST_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export OTTER_TEST_ROOT
export NO_COLOR=1

# shellcheck source=../lib/common.sh
source "${OTTER_TEST_ROOT}/lib/common.sh"
# shellcheck source=../lib/checks.sh
source "${OTTER_TEST_ROOT}/lib/checks.sh"
# shellcheck source=../lib/template.sh
source "${OTTER_TEST_ROOT}/lib/template.sh"

passed=0
failed=0

assert_ok() {
    local desc="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        printf 'PASS: %s\n' "$desc"
        passed=$((passed + 1))
    else
        printf 'FAIL: %s\n' "$desc" >&2
        failed=$((failed + 1))
    fi
}

assert_fail() {
    local desc="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        printf 'FAIL (expected failure): %s\n' "$desc" >&2
        failed=$((failed + 1))
    else
        printf 'PASS: %s\n' "$desc"
        passed=$((passed + 1))
    fi
}

assert_ok "otter --help exits 0" "${OTTER_TEST_ROOT}/bin/otter" --help
assert_ok "otter --version exits 0" "${OTTER_TEST_ROOT}/bin/otter" --version
assert_ok "otter install --dry-run exits 0" "${OTTER_TEST_ROOT}/bin/otter" install --dry-run
assert_ok "otter_detect_arch x86_64" bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; OTTER_ARCH_OVERRIDE=x86_64 otter_detect_arch && [[ \"\$OTTER_TTYD_ARCH:\$OTTER_CFD_ARCH\" == 'x86_64:amd64' ]]"
assert_ok "otter_detect_arch aarch64" bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; OTTER_ARCH_OVERRIDE=aarch64 otter_detect_arch && [[ \"\$OTTER_TTYD_ARCH:\$OTTER_CFD_ARCH\" == 'aarch64:arm64' ]]"
assert_fail "otter_detect_arch rejects sparc64" bash -c "source '${OTTER_TEST_ROOT}/lib/common.sh'; OTTER_ARCH_OVERRIDE=sparc64 otter_detect_arch"
assert_fail "otter quick rejects invalid protocol" "${OTTER_TEST_ROOT}/bin/otter" quick --protocol invalidproto
assert_fail "otter quick rejects privileged port" "${OTTER_TEST_ROOT}/bin/otter" quick --port 80

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
cat > "${tmp_dir}/sample.tmpl" <<'EOF'
host={{DOMAIN}}
secret={{SECRET}}
EOF
assert_ok "otter_render_template substitutes variables" otter_render_template "${tmp_dir}/sample.tmpl" "${tmp_dir}/out.txt" "DOMAIN=term.example.com" "SECRET=a&b/c\\d"
assert_ok "otter_render_template preserves literal special chars" grep -Fq 'secret=a&b/c\d' "${tmp_dir}/out.txt"
assert_fail "otter_render_template fails on missing placeholder" otter_render_template "${tmp_dir}/sample.tmpl" "${tmp_dir}/fail.txt" "DOMAIN=term.example.com"

ss_ok=$'Netid State  Recv-Q Send-Q Local Address:Port Peer Address:Port\ntcp   LISTEN 0      128    127.0.0.1:7681     0.0.0.0:*'
ss_bad=$'Netid State  Recv-Q Send-Q Local Address:Port Peer Address:Port\ntcp   LISTEN 0      128    0.0.0.0:7681       0.0.0.0:*'
ss_bad6=$'Netid State  Recv-Q Send-Q Local Address:Port Peer Address:Port\ntcp   LISTEN 0      128    [::]:8080          [::]:*'
assert_ok "loopback check passes on 127.0.0.1:7681" otter_check_loopback_only 7681 --require-listening "$ss_ok"
assert_fail "loopback check rejects 0.0.0.0:7681" otter_check_loopback_only 7681 --require-listening "$ss_bad"
assert_fail "loopback check rejects [::]:8080" otter_check_loopback_only 8080 --require-listening "$ss_bad6"

printf '\nResults: %d passed, %d failed\n' "$passed" "$failed"
[[ "$failed" -eq 0 ]]
