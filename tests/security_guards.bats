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
