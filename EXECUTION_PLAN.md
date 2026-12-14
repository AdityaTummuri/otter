# Otter — Master Execution & Repository Plan

This document translates the rough design in [OTTER_BUILD_PLAN.md](./OTTER_BUILD_PLAN.md) and the system architecture in [README.md](./README.md) into a concrete repository layout, a phase-wise engineering execution plan, and a complete inventory of required user-provided resources.

---

## 1. Build Plan Audit & Engineering Enhancements

The baseline architecture in `OTTER_BUILD_PLAN.md` (`phone → Cloudflare Edge → outbound cloudflared → 127.0.0.1 → ttyd/code-server`) is sound, but productionizing it for campus/corporate Wi-Fi requires addressing six real-world gaps:

| # | Gap in Rough Build Plan | Engineering Fix Included in This Plan |
| :--- | :--- | :--- |
| 1 | **`cloudflared` defaults to QUIC (`UDP/7844`)**, which many campus firewalls drop | Configure `protocol: http2` (`TCP/443` outbound) as the primary/fallback transport in `config.yml` and `otter quick` |
| 2 | **Raw `bash` inside `ttyd` dies on mobile disconnects** (phone sleep, Wi-Fi ↔ 5G handoff) | Wrap the interactive shell in `tmux new-session -A -s otter` with a mobile-friendly `tmux.conf` |
| 3 | **Passing `-c ${TTYD_CRED}` on CLI exposes credentials** in `/proc/<pid>/cmdline` (`ps aux`) | Add systemd `ProtectProc=invisible` / dedicated user support, strict `0600` `/etc/otter.env`, and optional Basic-Auth-off mode once Cloudflare Access is verified |
| 4 | **`After=network.target` fires before Wi-Fi DHCP completes** at boot | Use `After=network-online.target`, `Wants=network-online.target`, `Restart=always`, `RestartSec=5`, and `StartLimitIntervalSec=0` |
| 5 | **Laptop idle/lid-close suspend drops the tunnel** | Document and support `systemd-inhibit` / `systemd-logind` overrides for plugged-in remote operation |
| 6 | **Phase 3 swaps `ttyd` out** and lacks binary checksum checks | Auto-detect `uname -m` (`x86_64`/`aarch64`), verify SHA-256 checksums, and support **side-by-side multi-ingress** (`term.<domain>` + `ide.<domain>`) |

---

## 2. Target Repository Structure

Otter is a lightweight, POSIX/Bash-native systems toolkit with zero heavy language runtime requirements (no Node.js/Python needed on the laptop to manage the terminal tunnel).

```text
otter/
├── README.md                              # Technical architecture, Mermaid & ASCII block diagrams
├── EXECUTION_PLAN.md                      # This execution & repository blueprint
├── OTTER_BUILD_PLAN.md                    # Original rough build plan (reference)
├── LICENSE                                # MIT license
├── Makefile                               # Targets: install, quick, setup, doctor, test, lint, uninstall
│
├── bin/
│   └── otter                              # Main CLI entrypoint
│
├── lib/
│   ├── common.sh                          # Logging, colors, OS/arch detection, sudo guards
│   ├── checks.sh                          # Preflight checks (loopback bind audit, outbound 443, systemd)
│   └── template.sh                        # Safe template variable substitution engine
│
├── scripts/
│   ├── install-deps.sh                    # Downloads + SHA-256 verifies ttyd & cloudflared; checks tmux/curl
│   ├── install-code-server.sh             # Phase 3: installs code-server & writes hardened config
│   ├── setup-phase2.sh                    # Phase 2: tunnel login/create/DNS route + /etc/otter.env + systemd
│   ├── doctor.sh                          # End-to-end diagnostics & security audit
│   └── uninstall.sh                       # Clean idempotent teardown of units, env, config, binaries
│
├── templates/
│   ├── cloudflared-config.yml.tmpl        # Named tunnel ingress (term.<domain>, optional ide.<domain>, 404 catch-all)
│   ├── otter.env.tmpl                     # Root-owned 0600 env file template for /etc/otter.env
│   ├── tmux.conf                          # Mobile-ergonomic tmux configuration
│   └── code-server-config.yaml.tmpl       # Phase 3 config (127.0.0.1:8080, password auth)
│
├── systemd/
│   ├── otter-ttyd.service.tmpl            # Systemd unit for ttyd + tmux
│   ├── otter-tunnel.service.tmpl          # Systemd unit for cloudflared tunnel run
│   └── otter-code-server.service.tmpl     # Systemd unit for code-server (Phase 3)
│
├── docs/
│   ├── CLOUDFLARE_ACCESS_SETUP.md         # Zero Trust Access setup (Email OTP / OAuth + optional API automation)
│   ├── MOBILE_ERGONOMICS.md               # Phone PWA Add-to-Home-Screen, virtual keyboards, tmux tips
│   ├── POWER_AND_LID.md                   # Lid-close & sleep management (systemd-inhibit / logind)
│   └── SECURITY.md                        # 4-ring threat model, credential rotation, low-priv OS user guide
│
├── tests/
│   ├── test_helper.bash                   # Bats test harness helpers & mocks
│   ├── cli_and_templates.bats             # Tests CLI parsing, arch mapping, and template rendering
│   ├── security_guards.bats             # Asserts no 0.0.0.0 bind, chmod 0600 env, and catch-all 404 ingress
│   └── uninstall.bats                     # Sandboxed teardown verification
│
└── .github/
    └── workflows/
        └── ci.yml                         # Automated shellcheck, shfmt, and bats CI pipeline
```

### File Responsibility Specification

| Path | Exact Responsibility |
| :--- | :--- |
| `bin/otter` | Single user-facing CLI dispatching `install`, `quick`, `setup`, `up`, `down`, `status`, `logs`, `doctor`, `ide`, `rotate-creds`, and `uninstall`. |
| `lib/common.sh` | Sets `set -euo pipefail`, maps `uname -m` (`x86_64`→`amd64`/`x86_64`, `aarch64`→`arm64`/`aarch64`), provides `log_info`/`log_warn`/`log_err`, and verifies `systemd`/`sudo`. |
| `lib/checks.sh` | Runs `ss -tulpn` assertions, checks outbound `TCP/443` connectivity to Cloudflare edge, and detects TLS MITM interception. |
| `lib/template.sh` | Safely renders `{{VAR}}` placeholders in `templates/` and `systemd/` without arbitrary shell evaluation. |
| `scripts/install-deps.sh` | Installs `ttyd` and `cloudflared` to `/usr/local/bin/`, verifies SHA-256 digests against release checksums, and verifies/installs `tmux`. |
| `scripts/setup-phase2.sh` | Orchestrates `cloudflared tunnel login`, `create`, `route dns`, writes `/etc/otter.env` (`0600`), renders `~/.cloudflared/config.yml`, and enables systemd services. |
| `scripts/install-code-server.sh` | Installs `code-server`, configures `127.0.0.1:8080` + password auth, and enables `otter-code-server.service`. |
| `scripts/doctor.sh` | Audits binaries, file permissions, loopback-only socket bindings, network transport (`http2` vs `quic`), and service journal errors. |
| `scripts/uninstall.sh` | Stops/disables systemd units, removes `/etc/otter.env`, cleans unit files, removes rendered config, and optionally removes binaries. |
| `Makefile` | Wraps developer and operator workflows (`make lint`, `make test`, `make install`, `make doctor`). |

---

## 3. Phase-Wise Execution Plan

### Phase 0 — Repository Scaffolding & Core Tooling
**Objective:** Build the modular CLI skeleton, shared Bash libraries, template engine, and CI checks before automating host modifications.

1. **Task 0.1 — Initialize Directory Tree & `Makefile`**
   - Create `bin/`, `lib/`, `scripts/`, `templates/`, `systemd/`, `docs/`, `tests/`, and `.github/workflows/`.
   - Create `Makefile` with targets: `lint` (`shellcheck` + `shfmt`), `test` (`bats tests/`), `install`, `quick`, `setup`, `doctor`, and `uninstall`.
2. **Task 0.2 — Implement Core Libraries (`lib/`)**
   - `lib/common.sh`: architecture normalization (`x86_64`, `aarch64`), dependency presence checks (`curl`, `wget`, `ss`, `systemctl`, `tmux`), safe temp-dir cleanup traps.
   - `lib/template.sh`: deterministic `{{KEY}}` substitution with validation that no unreplaced `{{...}}` tokens remain.
   - `lib/checks.sh`: socket check ensuring ports `7681` and `8080` are never bound to `0.0.0.0` or LAN IPs.
3. **Task 0.3 — Implement CLI Router (`bin/otter`)**
   - Support subcommands: `otter install`, `otter quick`, `otter setup`, `otter up`, `otter down`, `otter status`, `otter logs`, `otter doctor`, `otter ide [enable|disable]`, `otter rotate-creds`, `otter uninstall`, `otter --help`.
4. **Task 0.4 — Configure CI (`.github/workflows/ci.yml`)**
   - Run `shellcheck` across `bin/`, `lib/`, `scripts/` and run `bats tests/` on every push/PR.

**Phase 0 Acceptance Criteria:**
- `bin/otter --help` prints all subcommands cleanly.
- `make lint` and baseline `make test` exit `0`.

---

### Phase 1 — Quick Tunnel (Ephemeral Proof of Concept)
**Objective:** Deliver a working phone-to-laptop terminal behind campus NAT in ~10 minutes with zero accounts or custom domains.

1. **Task 1.1 — Dependency Installer (`scripts/install-deps.sh`)**
   - Detect CPU architecture (`uname -m`).
   - Download `ttyd` (`tsl0922/ttyd`) and `cloudflared` (`cloudflare/cloudflared`) static binaries to `/usr/local/bin/`.
   - Verify SHA-256 checksums before `chmod +x` and moving into `/usr/local/bin/`.
   - Verify `tmux` is installed (prompt/install via distro package manager if missing).
2. **Task 1.2 — Mobile-Friendly `tmux` Config (`templates/tmux.conf`)**
   - Enable mouse mode (`set -g mouse on`), increase scrollback (`history-limit 10000`), disable aggressive escape-time delay (`set -sg escape-time 0`), and keep a compact status bar suitable for narrow phone screens.
3. **Task 1.3 — Ephemeral Launcher (`otter quick`)**
   - Prompt securely (`read -rs`) for a passphrase (or auto-generate a high-entropy passphrase if requested) without writing it to shell history.
   - Start `ttyd -i 127.0.0.1 -p 7681 -W -c "<user>:<pass>" tmux -f <tmux.conf> new-session -A -s otter` in the background.
   - Start `cloudflared tunnel --url http://127.0.0.1:7681 --protocol http2` (configurable via flag `--protocol auto|http2|quic`).
   - Print the `https://<random>.trycloudflare.com` URL and register a `SIGINT`/`SIGTERM` trap to terminate both child processes cleanly.
4. **Task 1.4 — Mobile Ergonomics Documentation (`docs/MOBILE_ERGONOMICS.md`)**
   - Document Chrome/Safari "Add to Home Screen" PWA setup, mobile terminal keyboard options (e.g., `Ctrl`/`Esc`/`Tab` soft keys), and basic `tmux` gestures.

**Phase 1 Acceptance Criteria:**
- Running `otter quick` prints a valid `https://*.trycloudflare.com` URL.
- Opening the URL on a phone over mobile data prompts for HTTP Basic Auth and opens an interactive `tmux` + `bash` session.
- `ss -tulpn | grep 7681` shows `127.0.0.1:7681` only.
- Refreshing the phone browser reconnects to the exact same running `tmux` session.

---

### Phase 2 — Durable Tunnel, Cloudflare Access & Boot Persistence
**Objective:** Upgrade from ephemeral manual sessions to a permanent hostname, Zero Trust authentication, and automatic startup via `systemd`.

1. **Task 2.1 — Configuration & Systemd Templates**
   - `templates/cloudflared-config.yml.tmpl`:
     - `tunnel: {{TUNNEL_NAME}}`
     - `credentials-file: {{CREDENTIALS_FILE}}`
     - `protocol: http2` (default for campus Wi-Fi reliability)
     - `ingress:` mapping `term.{{DOMAIN}}` → `http://127.0.0.1:7681` and fallback `- service: http_status:404`
   - `templates/otter.env.tmpl`: holds `TTYD_CRED={{USER}}:{{PASS}}` and runtime flags.
   - `systemd/otter-ttyd.service.tmpl`:
     - `After=network-online.target`, `Wants=network-online.target`
     - `EnvironmentFile=/etc/otter.env`
     - `ProtectProc=invisible` (where supported by kernel/systemd) and `Restart=always`, `RestartSec=5`, `StartLimitIntervalSec=0`
   - `systemd/otter-tunnel.service.tmpl`:
     - `After=network-online.target otter-ttyd.service`
     - `ExecStart=/usr/local/bin/cloudflared tunnel --config {{CONFIG_PATH}} run {{TUNNEL_NAME}}`
     - `Restart=always`, `RestartSec=5`, `StartLimitIntervalSec=0`
2. **Task 2.2 — Interactive Durable Setup (`scripts/setup-phase2.sh` / `otter setup`)**
   - Authenticate via `cloudflared tunnel login` (creates `~/.cloudflared/cert.pem`).
   - Create named tunnel `otter` (idempotent if it already exists) and route DNS `term.<domain>`.
   - Write `/etc/otter.env` owned by `root:root` with strict `chmod 0600`.
   - Render `~/.cloudflared/config.yml` and install units into `/etc/systemd/system/`.
   - Run `systemctl daemon-reload` and `systemctl enable --now otter-ttyd otter-tunnel`.
3. **Task 2.3 — Cloudflare Zero Trust Access Guide (`docs/CLOUDFLARE_ACCESS_SETUP.md`)**
   - Walk through creating the Cloudflare Zero Trust Self-Hosted Application for `term.<domain>` with an **Allow** rule restricted to the user's email (One-Time PIN) or IdP.
   - Include an optional API-based automation snippet for users who supply a Cloudflare API Token.
4. **Task 2.4 — Operations, Credential Rotation & Power Docs**
   - Implement `otter up`, `otter down`, `otter status`, `otter logs`, and `otter rotate-creds`.
   - Write `docs/POWER_AND_LID.md` (`systemd-inhibit` / `HandleLidSwitchExternalPower=ignore`) and `docs/SECURITY.md`.

**Phase 2 Acceptance Criteria:**
- After a full laptop reboot, `systemctl status otter-ttyd otter-tunnel` reports `active (running)` without manual intervention.
- Unauthenticated requests to `https://term.<domain>` redirect (`302`) to Cloudflare Access login before ever touching the laptop.
- Authenticated requests reach `ttyd` + `tmux` cleanly.
- `/etc/otter.env` permissions are strictly `0600`.

---

### Phase 3 — Browser IDE Upgrade (`code-server`)
**Objective:** Add full VS Code in the browser (`127.0.0.1:8080`) without sacrificing the lightweight terminal path.

1. **Task 3.1 — `code-server` Installer (`scripts/install-code-server.sh`)**
   - Install `code-server` securely and render `templates/code-server-config.yaml.tmpl` to `~/.config/code-server/config.yaml` with `bind-addr: 127.0.0.1:8080` and hashed password auth.
2. **Task 3.2 — Systemd Service & Ingress Integration (`systemd/otter-code-server.service.tmpl`)**
   - Supervise `code-server` on `127.0.0.1:8080`.
   - Implement `otter ide enable` and `otter ide disable`:
     - **Side-by-side mode (default):** Keeps `term.<domain>` → `127.0.0.1:7681` and adds `ide.<domain>` → `127.0.0.1:8080` + `cloudflared tunnel route dns otter ide.<domain>`.
     - **Replace mode (`--replace-terminal`):** Switches `term.<domain>` directly to `127.0.0.1:8080` if only one subdomain is desired.
3. **Task 3.3 — Zero Trust Coverage Check**
   - Print explicit instructions/warnings to protect `ide.<domain>` under the same Cloudflare Access policy before enabling external access.

**Phase 3 Acceptance Criteria:**
- `https://ide.<domain>` loads VS Code + integrated terminal from mobile browser after Cloudflare Access + `code-server` password auth.
- `ss -tulpn | grep 8080` confirms `127.0.0.1:8080` only.
- `otter ide disable` cleanly stops `otter-code-server` and restores terminal-only ingress.

---

### Phase 4 — Diagnostics, Hardening & Automated Testing
**Objective:** Ensure failures on hostile networks are self-explanatory and every security invariant is continuously tested.

1. **Task 4.1 — Diagnostics Tool (`scripts/doctor.sh` / `otter doctor`)**
   - Verify binary versions and executable permissions (`ttyd`, `cloudflared`, `tmux`, optional `code-server`).
   - Verify `ss -tulpn` never shows `0.0.0.0:7681` or `0.0.0.0:8080`.
   - Verify `/etc/otter.env` is mode `0600`.
   - Probe outbound `TCP/443` to Cloudflare edge and warn if `UDP/7844` is blocked (recommending `protocol: http2`) or if TLS inspection is detected.
   - Summarize `systemd` status and tail recent errors if a unit is degraded.
2. **Task 4.2 — Clean Teardown (`scripts/uninstall.sh` / `otter uninstall`)**
   - Stop & disable `otter-ttyd`, `otter-tunnel`, and `otter-code-server`.
   - Remove unit files, `/etc/otter.env`, rendered configs, and optionally `/usr/local/bin/{ttyd,cloudflared}` + `code-server`.
3. **Task 4.3 — Automated Test Suite (`tests/*.bats`)**
   - `cli_and_templates.bats`: tests CLI dispatch, arch detection, and rendered YAML/systemd outputs.
   - `security_guards.bats`: asserts generated configs enforce `127.0.0.1`, include `http_status:404` catch-all, and enforce `0600` secret permissions.
   - `uninstall.bats`: tests teardown behavior in a mocked root/filesystem sandbox.

**Phase 4 Acceptance Criteria:**
- `otter doctor` outputs a clear PASS/WARN/FAIL report.
- `make lint` and `make test` pass 100% in CI and locally.
- `otter uninstall` leaves zero lingering systemd units or credential files.

---

## 4. Resources Required From Your Side

Before executing each phase, prepare the following accounts, credentials, and hardware/network resources:

### Phase 1 Resources (Minimal — Test Immediately)
| Resource | Details | Required? |
| :--- | :--- | :--- |
| **Linux Laptop** | `x86_64` or `aarch64` Linux OS with `systemd` and `sudo` access | **Required** |
| **Outbound Internet** | Campus/corporate Wi-Fi allowing outbound `TCP/443` without MITM TLS inspection | **Required** |
| **Terminal Passphrase** | Strong `username:password` pair chosen by you for `ttyd` Basic Auth | **Required** |
| **Smartphone** | Any Android/iOS browser on mobile data (4G/5G) for testing external reachability | **Required** |

### Phase 2 Resources (Durable Domain & Zero Trust)
| Resource | Details | Required? |
| :--- | :--- | :--- |
| **Cloudflare Account** | Free account at `dash.cloudflare.com` | **Required** |
| **Custom Domain Name** | A domain whose DNS nameservers point to Cloudflare (use an existing domain or register a cheap one via Cloudflare Registrar/Namecheap/Porkbun) | **Required** |
| **Cloudflare Zero Trust Plan** | Free tier (supports up to 50 users). *Note: Cloudflare's Zero Trust onboarding may ask for a payment method on file even for the \$0 Free tier.* | **Required** |
| **Allowlisted Email / IdP** | Your personal email address (for One-Time PIN login) or GitHub/Google OAuth app credentials if using social SSO | **Required** |
| **Tunnel Origin Cert (`cert.pem`)** | Obtained interactively via browser login when running `cloudflared tunnel login` (`~/.cloudflared/cert.pem`) | **Required** (auto-saved via OAuth) |
| **Cloudflare API Token** | Scoped token (`Zone:DNS:Edit`, `Account:Cloudflare Tunnel:Edit`, `Account:Access: Apps and Policies:Edit`) | **Optional** (only if automating DNS/Access instead of using the dashboard UI) |
| **Low-Privilege OS User** | Dedicated non-sudo user (e.g., `otter-shell`) if you want to restrict mobile shell privileges | **Optional** (Recommended) |

### Phase 3 Resources (`code-server` IDE)
| Resource | Details | Required? |
| :--- | :--- | :--- |
| **`code-server` Password** | Strong password stored hashed in `~/.config/code-server/config.yaml` | **Required for Phase 3** |
| **Second Subdomain (`ide.<domain>`)** | Free CNAME on your existing Cloudflare domain (if keeping `ttyd` on `term.<domain>` alongside `code-server`) | **Optional** |
| **Laptop RAM / CPU** | ~1–2 GB free RAM headroom for VS Code server + language servers | **Required for Phase 3** |

---

## 5. Master Execution Checklist

### Phase 0: Scaffolding & Tooling
- [ ] Create repo directory tree (`bin/`, `lib/`, `scripts/`, `templates/`, `systemd/`, `docs/`, `tests/`, `.github/workflows/`)
- [ ] Implement `lib/common.sh`, `lib/checks.sh`, `lib/template.sh`
- [ ] Implement `bin/otter` CLI router and `Makefile`
- [ ] Add `.github/workflows/ci.yml` (`shellcheck` + `bats`)

### Phase 1: Quick Tunnel
- [ ] Implement `scripts/install-deps.sh` with arch detection + SHA-256 verification
- [ ] Add `templates/tmux.conf`
- [ ] Implement `otter quick` (`ttyd` on `127.0.0.1:7681` + `cloudflared --protocol http2`)
- [ ] Write `docs/MOBILE_ERGONOMICS.md`
- [ ] Verify phone mobile-data connection and `127.0.0.1`-only binding

### Phase 2: Durable Zero Trust & Boot Persistence
- [ ] Create `templates/cloudflared-config.yml.tmpl`, `templates/otter.env.tmpl`, and `systemd/*.tmpl`
- [ ] Implement `scripts/setup-phase2.sh` (`otter setup`) and `otter rotate-creds`
- [ ] Implement `otter up`, `otter down`, `otter status`, `otter logs`
- [ ] Write `docs/CLOUDFLARE_ACCESS_SETUP.md`, `docs/POWER_AND_LID.md`, and `docs/SECURITY.md`
- [ ] Verify reboot persistence + Cloudflare Access OTP gate + `ttyd` auth

### Phase 3: Browser IDE Upgrade
- [ ] Implement `scripts/install-code-server.sh` and `templates/code-server-config.yaml.tmpl`
- [ ] Create `systemd/otter-code-server.service.tmpl`
- [ ] Implement `otter ide enable|disable` (multi-ingress `ide.<domain>` + replace option)
- [ ] Verify `https://ide.<domain>` behind Cloudflare Access and `127.0.0.1:8080` binding

### Phase 4: Diagnostics, Hardening & Tests
- [ ] Implement `scripts/doctor.sh` (`otter doctor`)
- [ ] Implement `scripts/uninstall.sh` (`otter uninstall`)
- [ ] Write `tests/cli_and_templates.bats`, `tests/security_guards.bats`, and `tests/uninstall.bats`
- [ ] Run full `make lint && make test` and verify clean `otter uninstall`
