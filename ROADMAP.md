# Otter — Roadmap to a Complete Product

## Current status

All phases in `EXECUTION_PLAN.md` (Phases 0–4) have code written. What's still missing:

- None of the acceptance criteria have been checked on a real deployment.
- A few known bugs remain.
- There's no clean way for someone else to install Otter.

**Owner key:** **Me** = can be done by the coding agent in this repo. **You** = needs your account, sudo, domain or phone.

**Suggested order:** M1 → M2 → M8 → M3 → M5 → M4 → M6 → M7. M3 comes early because real deployments usually turn up problems that sandbox tests miss.

---

## M1 — Save the work already done (Me, ~15 min)

- [x] Commit the 7 bug fixes and the new regression tests (`tests/regressions.bats`, `.shellcheckrc`).
- [x] Push, and confirm the GitHub CI run passes. It had been failing on every push until these fixes.

## M2 — Fix remaining known bugs (Me, ~half a day)

- [x] **Password check missing after `rotate-creds`:** a setup done with `--no-basic-auth` still has no password check afterwards, so the rotated password is never used. Fix: re-render `otter-ttyd.service` with `-c ${TTYD_CRED}` when credentials are added.
- [x] **Terminal service comes back after reboot:** `ide enable --replace-terminal` stops `otter-ttyd.service` but doesn't disable it, so it returns on reboot or `otter up`. Fix: use `systemctl disable --now`.
- [x] **Weak code-server password hash:** without `argon2`, the password is stored as plain SHA-256. Fix: refuse to continue, or install `argon2` automatically.
- [x] **Missing UDP/7844 check:** `otter doctor` doesn't check whether UDP/7844 (QUIC) is blocked, which Task 4.1 asks for.
- [x] **Untested commands:** `up`, `down`, `status` and `logs` have no tests. Add tests that use fake `systemctl` and `journalctl` commands.
- [x] **Untested-commands follow-up:** `otter ide` gained `--cs-config` so its tests (and users) don't overwrite the real `~/.config/code-server/config.yaml`.
- [x] **Found during M2:** `otter up` restarted disabled services (e.g. code-server after `otter ide disable`); it now starts only enabled units. Side-by-side `ide enable` re-enables ttyd after a previous `--replace-terminal`.
- [x] **Found during M2:** cloudflared would try to update itself (undoing version pinning, and failing because the service user can't write `/usr/local/bin`); added `--no-autoupdate`.
- [x] **Unpinned download versions:** `install` always takes the latest ttyd, cloudflared and code-server, so installs can't be reproduced and an upstream change could break them. Pin versions and allow `--version` overrides.

## M3 — Real-world testing against the plan's acceptance criteria (You + me, ~1 session)

This is the most important gap. Nothing has been confirmed end to end on a real setup.

| Phase | What to confirm | What's needed from you |
|---|---|---|
| 1 | A phone on mobile data opens the URL, gets a password prompt and a working tmux session. Refreshing reconnects to the same session. Port 7681 listens only on 127.0.0.1. | Your phone |
| 2 | Services come back after a reboot. Visiting `term.<domain>` without logging in redirects to Cloudflare Access (302). Logging in reaches the terminal. `/etc/otter.env` is mode 0600. | sudo, a domain on Cloudflare, Zero Trust set up |
| 3 | `ide.<domain>` loads VS Code behind Access, and code-server listens only on 127.0.0.1:8080. `otter ide disable` restores the terminal-only setup. | sudo, about 2 GB of free RAM |
| 4 | `otter doctor` gives a clear PASS/WARN/FAIL report. `otter uninstall` leaves no services or credential files behind. | sudo |

- [ ] Phase 1 checked
- [ ] Phase 2 checked
- [ ] Phase 3 checked
- [ ] Phase 4 checked
- [ ] Fix any bugs found during these checks

## M4 — Make it installable as a product (Me, ~1 day)

- [ ] **Installing `otter` itself:** right now you can only run it from the cloned repo. Add `make install-cli` (links it into `/usr/local/bin/otter`) and a one-line `install.sh`.
- [ ] **Releases:** version tags, a `CHANGELOG.md`, a GitHub Actions job that publishes release tarballs, and optionally a `.deb` package.
- [ ] **`otter update`:** updates Otter and the pinned binaries.
- [ ] **Shell tab completion** for bash and zsh.

## M5 — Security hardening (Me, ~1 day)

- [ ] **Enforce Cloudflare Access on the laptop too:** set cloudflared to reject any request without a valid Access login token. Today, if the Access policy is misconfigured, the tunnel stays open to anyone. This is the biggest security gain.
- [ ] **`otter access setup`:** create the Access app and policy through the Cloudflare API (today this is only a snippet in the docs). `otter setup` would refuse to finish until Access is protecting the URL.
- [ ] **Optional dedicated low-privilege user** for the web shell. It's listed in the original build plan's security checklist but not built.
- [ ] **Tighter systemd restrictions** for the tunnel and code-server services.

## M6 — Test coverage across machines (Me, ~1 day)

- [ ] Run CI on Ubuntu, Fedora and Arch.
- [ ] Check the ARM (aarch64) download names and checksum lookups.
- [ ] Add an integration test that runs `otter setup` end to end inside a container with real systemd, using a fake cloudflared.

## M7 — Docs and wrap-up (Me, ~half a day)

- [ ] Add a "Getting started" section to the README, a troubleshooting guide, and docs for every command.
- [ ] Tick the checkboxes in `EXECUTION_PLAN.md` (all are still unchecked) and mark it complete.

---

## Decisions needed from you

1. **Domain:** which domain will you use, and is it already on Cloudflare?
2. **Supported Linux distributions:** just Debian/Ubuntu, or Fedora and Arch too?
3. **How people install it:** git clone plus `make install`, a one-line installer, or a `.deb` package?
4. **Shell account:** should the web shell run as your own account (full sudo from your phone) or as a restricted user?
