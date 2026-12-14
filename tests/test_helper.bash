#!/usr/bin/env bash
# Shared helpers for Otter Bats tests.

OTTER_TEST_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export OTTER_TEST_ROOT
export NO_COLOR=1
