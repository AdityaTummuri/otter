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
ss_bad_iface=$'Netid State  Recv-Q Send-Q Local Address:Port Peer Address:Port\ntcp   LISTEN 0      128    100.114.246.65%tailscale0:7681 0.0.0.0:*'
assert_ok "loopback check passes on 127.0.0.1:7681" otter_check_loopback_only 7681 --require-listening "$ss_ok"
assert_fail "loopback check rejects 0.0.0.0:7681" otter_check_loopback_only 7681 --require-listening "$ss_bad"
assert_fail "loopback check rejects [::]:8080" otter_check_loopback_only 8080 --require-listening "$ss_bad6"
assert_fail "loopback check rejects interface-scoped 100.x%tailscale0:7681" otter_check_loopback_only 7681 --require-listening "$ss_bad_iface"

# Phase 2 tests
assert_ok "otter setup --help exits 0" "${OTTER_TEST_ROOT}/bin/otter" setup --help
assert_ok "otter rotate-creds --help exits 0" "${OTTER_TEST_ROOT}/bin/otter" rotate-creds --help
assert_fail "otter setup rejects invalid domain" "${OTTER_TEST_ROOT}/bin/otter" setup --domain "invalid_domain" --dry-run

phase2_dir="${tmp_dir}/phase2"
assert_ok "otter setup --dry-run-dir renders Phase 2 artifacts" "${OTTER_TEST_ROOT}/bin/otter" setup --domain example.com --auto-pass --dry-run-dir "$phase2_dir"
assert_ok "config.yml binds term.example.com to 127.0.0.1:7681" grep -Fq 'service: http://127.0.0.1:7681' "${phase2_dir}/config.yml"
assert_ok "config.yml includes catch-all 404" grep -Fq 'service: http_status:404' "${phase2_dir}/config.yml"
assert_ok "config.yml sets protocol http2" grep -Fq 'protocol: http2' "${phase2_dir}/config.yml"
assert_ok "otter-ttyd.service enables ProtectProc=invisible" grep -Fq 'ProtectProc=invisible' "${phase2_dir}/otter-ttyd.service"
assert_ok "otter-tunnel.service orders after network-online.target" grep -Fq 'After=network-online.target otter-ttyd.service' "${phase2_dir}/otter-tunnel.service"
assert_ok "otter.env has mode 0600" otter_check_file_mode "${phase2_dir}/otter.env" 600

old_cred="$(grep '^TTYD_CRED=' "${phase2_dir}/otter.env")"
assert_ok "otter rotate-creds updates env file" "${OTTER_TEST_ROOT}/bin/otter" rotate-creds --env-file "${phase2_dir}/otter.env" --user alice --auto-pass --no-restart
new_cred="$(grep '^TTYD_CRED=' "${phase2_dir}/otter.env")"
assert_ok "otter rotate-creds changes TTYD_CRED" test "$old_cred" != "$new_cred"
assert_ok "otter rotate-creds preserves 0600 mode" otter_check_file_mode "${phase2_dir}/otter.env" 600
assert_ok "otter rotate-creds preserves OTTER_DOMAIN" grep -Fq 'OTTER_DOMAIN=example.com' "${phase2_dir}/otter.env"

chmod 644 "${phase2_dir}/otter.env"
assert_fail "otter_check_file_mode rejects 0644 env file" otter_check_file_mode "${phase2_dir}/otter.env" 600

phase2_noauth="${tmp_dir}/phase2-noauth"
assert_ok "otter setup --no-basic-auth --dry-run-dir succeeds" "${OTTER_TEST_ROOT}/bin/otter" setup --domain example.com --no-basic-auth --dry-run-dir "$phase2_noauth"
assert_fail "otter-ttyd.service omits -c when --no-basic-auth is used" grep -Fq 'TTYD_CRED' "${phase2_noauth}/otter-ttyd.service"

# Phase 3 tests
assert_ok "otter ide --help exits 0" "${OTTER_TEST_ROOT}/bin/otter" ide --help
assert_ok "install-code-server.sh --help exits 0" "${OTTER_TEST_ROOT}/scripts/install-code-server.sh" --help
assert_ok "otter ide enable (side-by-side) dry-run succeeds" "${OTTER_TEST_ROOT}/bin/otter" ide enable --env-file "${phase2_dir}/otter.env" --cf-dir "$phase2_dir" --auto-pass --dry-run-dir "$phase2_dir"
assert_ok "code-server-config.yaml binds 127.0.0.1:8080" grep -Fq 'bind-addr: 127.0.0.1:8080' "${phase2_dir}/code-server-config.yaml"
assert_ok "code-server-config.yaml has hashed-password" grep -Eq 'hashed-password: ".+"' "${phase2_dir}/code-server-config.yaml"
assert_ok "code-server-config.yaml has mode 0600" otter_check_file_mode "${phase2_dir}/code-server-config.yaml" 600
assert_ok "side-by-side config.yml routes term.example.com" grep -Fq 'hostname: term.example.com' "${phase2_dir}/config.yml"
assert_ok "side-by-side config.yml routes ide.example.com" grep -Fq 'hostname: ide.example.com' "${phase2_dir}/config.yml"
assert_ok "side-by-side config.yml targets 127.0.0.1:8080" grep -Fq 'service: http://127.0.0.1:8080' "${phase2_dir}/config.yml"
assert_ok "side-by-side config.yml preserves catch-all 404" grep -Fq 'service: http_status:404' "${phase2_dir}/config.yml"

assert_ok "otter ide enable --replace-terminal dry-run succeeds" "${OTTER_TEST_ROOT}/bin/otter" ide enable --replace-terminal --env-file "${phase2_dir}/otter.env" --cf-dir "$phase2_dir" --auto-pass --dry-run-dir "$phase2_dir"
assert_fail "replace-terminal omits ide.example.com" grep -Fq 'hostname: ide.example.com' "${phase2_dir}/config.yml"
assert_ok "replace-terminal routes term.example.com to 8080" grep -Fq 'service: http://127.0.0.1:8080' "${phase2_dir}/config.yml"

assert_ok "otter ide disable dry-run succeeds" "${OTTER_TEST_ROOT}/bin/otter" ide disable --env-file "${phase2_dir}/otter.env" --cf-dir "$phase2_dir" --dry-run-dir "$phase2_dir"
assert_fail "ide disable removes 127.0.0.1:8080" grep -Fq '127.0.0.1:8080' "${phase2_dir}/config.yml"
assert_ok "ide disable restores 127.0.0.1:7681" grep -Fq 'service: http://127.0.0.1:7681' "${phase2_dir}/config.yml"
assert_ok "ide disable keeps catch-all 404" grep -Fq 'service: http_status:404' "${phase2_dir}/config.yml"

# Phase 4 tests (doctor & uninstall)
assert_ok "otter doctor --help exits 0" "${OTTER_TEST_ROOT}/bin/otter" doctor --help
assert_ok "otter uninstall --help exits 0" "${OTTER_TEST_ROOT}/bin/otter" uninstall --help

phase4_dir="${tmp_dir}/phase4"
mkdir -p "${phase4_dir}/systemd" "${phase4_dir}/cf" "${phase4_dir}/cs" "${phase4_dir}/bin"
"${OTTER_TEST_ROOT}/bin/otter" setup --domain example.com --auto-pass --dry-run-dir "$phase4_dir" >/dev/null 2>&1
"${OTTER_TEST_ROOT}/bin/otter" ide enable --env-file "${phase4_dir}/otter.env" --cf-dir "$phase4_dir" --auto-pass --dry-run-dir "$phase4_dir" >/dev/null 2>&1
mv "${phase4_dir}/config.yml" "${phase4_dir}/cf/config.yml"
mv "${phase4_dir}/code-server-config.yaml" "${phase4_dir}/cs/config.yaml"
mv "${phase4_dir}/otter-ttyd.service" "${phase4_dir}/systemd/"
mv "${phase4_dir}/otter-tunnel.service" "${phase4_dir}/systemd/"
mv "${phase4_dir}/otter-code-server.service" "${phase4_dir}/systemd/"
printf '#!/bin/sh\n' > "${phase4_dir}/bin/ttyd"
printf '#!/bin/sh\n' > "${phase4_dir}/bin/cloudflared"
printf '#!/bin/sh\n' > "${phase4_dir}/bin/code-server"
chmod +x "${phase4_dir}/bin/ttyd" "${phase4_dir}/bin/cloudflared" "${phase4_dir}/bin/code-server"

assert_ok "otter doctor passes on valid sandboxed configs" "${OTTER_TEST_ROOT}/bin/otter" doctor --offline \
    --env-file "${phase4_dir}/otter.env" --cf-dir "${phase4_dir}/cf" \
    --cs-config "${phase4_dir}/cs/config.yaml" --systemd-dir "${phase4_dir}/systemd"

chmod 644 "${phase4_dir}/otter.env"
assert_fail "otter doctor fails on 0644 otter.env" "${OTTER_TEST_ROOT}/bin/otter" doctor --offline \
    --env-file "${phase4_dir}/otter.env" --cf-dir "${phase4_dir}/cf" \
    --cs-config "${phase4_dir}/cs/config.yaml" --systemd-dir "${phase4_dir}/systemd"
chmod 600 "${phase4_dir}/otter.env"

assert_fail "otter doctor fails when ss shows 0.0.0.0:7681" env OTTER_SS_FIXTURE="$ss_bad" "${OTTER_TEST_ROOT}/bin/otter" doctor --offline \
    --env-file "${phase4_dir}/otter.env" --cf-dir "${phase4_dir}/cf" \
    --cs-config "${phase4_dir}/cs/config.yaml" --systemd-dir "${phase4_dir}/systemd"

assert_ok "otter uninstall --dry-run succeeds" "${OTTER_TEST_ROOT}/bin/otter" uninstall --dry-run --skip-systemctl \
    --env-file "${phase4_dir}/otter.env" --systemd-dir "${phase4_dir}/systemd" \
    --cf-dir "${phase4_dir}/cf" --cs-config "${phase4_dir}/cs/config.yaml" \
    --bin-dir "${phase4_dir}/bin" --remove-binaries --remove-code-server
assert_ok "otter uninstall --dry-run preserves files" test -f "${phase4_dir}/otter.env"

assert_ok "otter uninstall --yes removes units, env, configs, and binaries" "${OTTER_TEST_ROOT}/bin/otter" uninstall --yes --skip-systemctl \
    --env-file "${phase4_dir}/otter.env" --systemd-dir "${phase4_dir}/systemd" \
    --cf-dir "${phase4_dir}/cf" --cs-config "${phase4_dir}/cs/config.yaml" \
    --bin-dir "${phase4_dir}/bin" --remove-binaries --remove-code-server
assert_fail "otter.env removed" test -e "${phase4_dir}/otter.env"
assert_fail "cf config.yml removed" test -e "${phase4_dir}/cf/config.yml"
assert_fail "code-server config.yaml removed" test -e "${phase4_dir}/cs/config.yaml"
assert_fail "systemd unit removed" test -e "${phase4_dir}/systemd/otter-ttyd.service"
assert_fail "ttyd binary removed" test -e "${phase4_dir}/bin/ttyd"
assert_ok "otter uninstall second run is idempotent" "${OTTER_TEST_ROOT}/bin/otter" uninstall --yes --skip-systemctl \
    --env-file "${phase4_dir}/otter.env" --systemd-dir "${phase4_dir}/systemd" \
    --cf-dir "${phase4_dir}/cf" --cs-config "${phase4_dir}/cs/config.yaml" \
    --bin-dir "${phase4_dir}/bin" --remove-binaries --remove-code-server

printf '\nResults: %d passed, %d failed\n' "$passed" "$failed"
[[ "$failed" -eq 0 ]]
