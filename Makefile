SHELL := /usr/bin/env bash

.PHONY: help lint test install quick setup doctor uninstall

BIN_FILES := bin/otter
LIB_FILES := $(wildcard lib/*.sh)
SCRIPT_FILES := $(wildcard scripts/*.sh)
ALL_SH := $(BIN_FILES) $(LIB_FILES) $(SCRIPT_FILES)

help:
	@echo "Otter Makefile targets:"
	@echo "  make lint       Run shellcheck, shfmt (if installed), and bash -n syntax checks"
	@echo "  make test       Run bats test suite (tests/*.bats)"
	@echo "  make install    Install Phase 1 dependencies (ttyd, cloudflared, tmux)"
	@echo "  make quick      Launch ephemeral Phase 1 quick tunnel"
	@echo "  make setup      Run Phase 2 durable setup (Cloudflare tunnel + systemd)"
	@echo "  make doctor     Run diagnostics (not yet implemented)"
	@echo "  make uninstall  Remove Otter units and configs (not yet implemented)"

lint:
	@echo "Running bash -n syntax checks..."
	@for f in $(ALL_SH); do bash -n "$$f"; done
	@if command -v shellcheck >/dev/null 2>&1; then \
		echo "Running shellcheck..."; \
		shellcheck -x $(ALL_SH); \
	else \
		echo "shellcheck not installed; skipping shellcheck (install shellcheck for full lint)."; \
	fi
	@if command -v shfmt >/dev/null 2>&1; then \
		echo "Running shfmt check..."; \
		shfmt -d -i 4 $(ALL_SH); \
	else \
		echo "shfmt not installed; skipping shfmt check."; \
	fi

test:
	@if command -v bats >/dev/null 2>&1; then \
		bats tests/; \
	else \
		echo "bats not installed; running standalone bash test runner..."; \
		bash tests/run_tests.sh; \
	fi

install:
	@./bin/otter install

quick:
	@./bin/otter quick

setup:
	@./bin/otter setup

doctor:
	@./bin/otter doctor

uninstall:
	@./bin/otter uninstall
