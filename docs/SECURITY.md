# Otter Security Model & Operations Guide

Otter exposes an interactive shell on your personal laptop across untrusted networks. Always treat your tunnel endpoint and credentials with the same care as an SSH private key.

---

## 1. Four-Ring Defense-in-Depth

1. **Ring 1 — Cloudflare Zero Trust Edge:**
   In Phase 2+, Cloudflare Access terminates TLS 1.3 at the edge and blocks unauthenticated visitors before any packet traverses the tunnel. See [CLOUDFLARE_ACCESS_SETUP.md](./CLOUDFLARE_ACCESS_SETUP.md).
2. **Ring 2 — Outbound Tunnel Cryptography (`cloudflared`):**
   `cloudflared` dials outbound over `TCP/443` (`protocol: http2`) or QUIC using tunnel credentials (`~/.cloudflared/<UUID>.json`). Your laptop keeps **zero inbound open ports** on Wi-Fi/Ethernet.
   Always keep `- service: http_status:404` as the final catch-all rule in `~/.cloudflared/config.yml`.
3. **Ring 3 — Loopback-Only Socket Isolation (`127.0.0.1`):**
   `ttyd` (`-i 127.0.0.1`) and `code-server` (`127.0.0.1:8080`) listen strictly on `127.0.0.1`. Verify at any time with:
   ```bash
   ss -tulpn | grep -E '7681|8080'
   ```
   Never bind either service to `0.0.0.0`.
4. **Ring 4 — Application Auth & OS Privilege Separation:**
   `/etc/otter.env` is installed `root:root` with mode `0600` (`chmod 0600`) so unprivileged local users cannot read `TTYD_CRED`.

---

## 2. Mitigating `/proc/<pid>/cmdline` Exposure

`ttyd` accepts Basic Auth credentials via `-c "${TTYD_CRED}"`. On multi-user Linux systems, command-line arguments can be inspected in `/proc/<pid>/cmdline` unless `/proc` visibility is restricted:

- `otter-ttyd.service` sets `ProtectProc=invisible` in systemd.
- For stronger isolation on shared laptops, run `otter setup --run-user otter-shell` with a dedicated low-privilege user (see Section 4) **and** enable Cloudflare Access (Ring 1) so you can optionally switch to `--no-basic-auth` once Access is verified.

---

## 3. Rotating Credentials

Rotate `ttyd` Basic Auth credentials immediately if you suspect shoulder-surfing or accidentally shared a credential:

```bash
otter rotate-creds
# or auto-generate a new 24-character passphrase:
otter rotate-creds --auto-pass
```

`otter rotate-creds` atomically updates `/etc/otter.env` while preserving `0600` permissions and restarts `otter-ttyd.service`.

---

## 4. Dedicated Low-Privilege OS User (Optional, Recommended)

If you do not need full `sudo` privileges from your phone, run `ttyd` under a restricted account:

```bash
sudo useradd -m -s /bin/bash otter-shell
# Note: cloudflared still needs its ~/.cloudflared/ credentials readable by --run-user.
./bin/otter setup --domain <yourdomain> --run-user otter-shell
```

---

## 5. Institutional Acceptable Use Policy (AUP)

Even though outbound `TCP/443` traffic is permitted by campus/corporate stateful firewalls, verify that running a persistent remote shell complies with your institution's Acceptable Use Policy.
