# Otter — Build Plan

**Otter** = your Linux laptop's terminal (and later, full IDE), reachable from your
phone, even though the laptop sits behind your college WiFi firewall.

It works the same way Orca Mobile works: the laptop dials **outbound** to a public
relay (Cloudflare's free edge) over HTTPS/443. Your phone reaches that public URL from
its mobile data. Neither device ever accepts an inbound connection, so no NAT and no
firewall rule has to be opened. The college firewall only ever sees ordinary outbound
HTTPS, which it allows.

---

## Why this is the only shape that works

- Your laptop is **not** publicly reachable — it's hidden behind college NAT/firewall.
  Nothing can connect *to* it.
- The one thing the laptop *can* do is connect **out** on 443 (normal web traffic).
- So we need a public meeting point the laptop reaches outbound. That's the tunnel.
- Phone (open mobile data) → public URL → Cloudflare edge → outbound tunnel → laptop.

```
[ phone on mobile data ]            [ Cloudflare edge ]            [ Linux laptop on college wifi ]
        browser/app  --- https 443 --->  public URL  <--- https 443 (outbound) ---  cloudflared --> ttyd --> bash
```

`ttyd` listens only on `127.0.0.1` (never on the network). The ONLY path in is the
tunnel, and the tunnel is gated by a login. That is the whole security model — protect
the login and nothing else can reach the shell.

---

## Phases

- **Phase 1 — Prove it (quick tunnel).** Full terminal on the phone in ~10 min. Random
  URL, manual start. Good for testing today.
- **Phase 2 — Make it durable.** Stable URL, real login (Cloudflare Access), auto-start
  on boot. Needs a free domain on Cloudflare.
- **Phase 3 — IDE upgrade.** Swap `ttyd` for `code-server` (VS Code in the browser) on
  the same tunnel.

---

## Prerequisites

- A Linux laptop (these commands assume 64-bit Intel/AMD = `x86_64`/`amd64`).
  - If it's ARM (e.g. some handhelds), use the `aarch64` / `arm64` download variants.
    Check with: `uname -m` (`x86_64` → use as written; `aarch64` → use ARM URLs).
- `sudo` access.
- Outbound internet on the laptop (you have it — that's how it browses).
- A phone with a browser (any OS). No app store install required for Phase 1.

---

## Phase 1 — Prove it (quick tunnel)

### 1. Install `ttyd` (serves your shell as a web terminal)

```bash
# x86_64:
sudo wget -O /usr/local/bin/ttyd \
  https://github.com/tsl0922/ttyd/releases/latest/download/ttyd.x86_64
# (ARM: ...releases/latest/download/ttyd.aarch64)
sudo chmod +x /usr/local/bin/ttyd
ttyd --version   # sanity check
```

Distro-package alternative (if you prefer): `sudo apt install ttyd` (Debian/Ubuntu),
`sudo dnf install ttyd` (Fedora), `sudo pacman -S ttyd` (Arch). The static binary above
is the most portable.

### 2. Install `cloudflared` (the outbound tunnel)

```bash
# x86_64:
sudo wget -O /usr/local/bin/cloudflared \
  https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64
# (ARM: ...releases/latest/download/cloudflared-linux-arm64)
sudo chmod +x /usr/local/bin/cloudflared
cloudflared --version   # sanity check
```

### 3. Start the terminal server (localhost only, login required)

Pick a LONG password — this is a bash shell on the internet.

```bash
ttyd -i 127.0.0.1 -p 7681 -W -c myuser:'CHANGE-THIS-TO-A-LONG-PASSPHRASE' bash
```

Flags: `-i 127.0.0.1` = bind to localhost only · `-p 7681` = local port ·
`-W` = writable (lets you type; newer ttyd is read-only without it) ·
`-c user:pass` = basic auth · `bash` = the shell to spawn.

Leave this running. Open a **second** terminal for the next step.

### 4. Start the tunnel

```bash
cloudflared tunnel --url http://127.0.0.1:7681
```

It prints a line like:

```
https://random-three-words.trycloudflare.com
```

**That URL is your terminal.** Leave this running too.

### 5. Connect from the phone

1. Open the `https://…trycloudflare.com` URL in the phone browser.
2. Enter the username/password from step 3.
3. You're in your laptop's bash.
4. Browser menu → **Add to Home Screen** → opens full-screen like an app.

### Phase 1 notes / limits

- The quick-tunnel URL is **random and changes every time** you restart `cloudflared`.
- Both `ttyd` and `cloudflared` stop when you close their terminals / log out.
- This is fine for testing. Phase 2 removes all three annoyances.

---

## Phase 2 — Make it durable (stable URL + real login + auto-start)

Needs a domain added to a free Cloudflare account (you can register a cheap one, or
move an existing domain's DNS to Cloudflare — both free for this).

### 1. Authenticate cloudflared to your account

```bash
cloudflared tunnel login          # opens a browser; pick your domain
```

### 2. Create a named tunnel + route a hostname

```bash
cloudflared tunnel create otter
# note the Tunnel ID it prints, and the credentials file path
cloudflared tunnel route dns otter term.YOURDOMAIN.com
```

### 3. Config file

Create `~/.cloudflared/config.yml`:

```yaml
tunnel: otter
credentials-file: /home/YOURUSER/.cloudflared/<TUNNEL-ID>.json

ingress:
  - hostname: term.YOURDOMAIN.com
    service: http://127.0.0.1:7681
  - service: http_status:404
```

### 4. Lock it behind Cloudflare Access (email login, free)

In the Cloudflare dashboard → **Zero Trust → Access → Applications → Add a
self-hosted app**:

- Application domain: `term.YOURDOMAIN.com`
- Policy: **Allow**, rule = **Emails** → your email only (one-time PIN to sign in).

Now even before the ttyd password, a stranger hitting the URL must pass Cloudflare's
login. Two locked doors. (You can keep the ttyd `-c` password as a second factor, or
drop it once Access is in place — your call.)

### 5. Run both as systemd services (auto-start on boot)

`/etc/systemd/system/otter-ttyd.service`:

```ini
[Unit]
Description=Otter ttyd terminal
After=network.target

[Service]
# store the password in an env file, not here in plaintext
EnvironmentFile=/etc/otter.env
ExecStart=/usr/local/bin/ttyd -i 127.0.0.1 -p 7681 -W -c ${TTYD_CRED} bash
Restart=always
User=YOURUSER

[Install]
WantedBy=multi-user.target
```

`/etc/otter.env` (root-owned, `chmod 600`):

```
TTYD_CRED=myuser:A-LONG-PASSPHRASE
```

`/etc/systemd/system/otter-tunnel.service`:

```ini
[Unit]
Description=Otter cloudflared tunnel
After=network.target otter-ttyd.service

[Service]
ExecStart=/usr/local/bin/cloudflared tunnel run otter
Restart=always
User=YOURUSER

[Install]
WantedBy=multi-user.target
```

Enable:

```bash
sudo chmod 600 /etc/otter.env
sudo systemctl daemon-reload
sudo systemctl enable --now otter-ttyd otter-tunnel
sudo systemctl status otter-ttyd otter-tunnel
```

Now `https://term.YOURDOMAIN.com` is always your terminal, survives reboots, and the
URL never changes.

---

## Phase 3 — IDE upgrade (optional, later)

Replace `ttyd` with `code-server` (full VS Code + integrated terminal in the browser),
pointed at the same tunnel.

```bash
curl -fsSL https://code-server.dev/install.sh | sh
# runs on 127.0.0.1:8080 by default, with its own password in ~/.config/code-server/config.yaml
```

Then change the ingress service in `config.yml` (or the systemd unit) from
`http://127.0.0.1:7681` to `http://127.0.0.1:8080`, and restart the tunnel. You now get
an editor + terminal from the phone/tablet, same access path.

---

## Security checklist (do not skip)

- [ ] `ttyd` bound to `127.0.0.1` only — never `-i 0.0.0.0`.
- [ ] Strong, unique password on `ttyd` (`-c`). Treat it like an SSH key.
- [ ] Phase 2: Cloudflare Access policy limited to **your** email only.
- [ ] Password/creds live in `/etc/otter.env` (chmod 600), not in unit files or shell history.
- [ ] Consider a dedicated low-priv user for the shell if you don't need full sudo from the phone.
- [ ] Remember: anyone who gets the URL **and** the login has your shell. Rotate the
      password if you ever paste the URL somewhere shared.

> Note: routing around restrictions the college network put in place may breach their
> acceptable-use policy even though it's just outbound HTTPS. The traffic is allowed by
> the firewall; whether it's allowed by the rulebook is a separate question. Your call.

---

## Troubleshooting

- **Phone shows the URL but no password prompt / blank page** → `ttyd` isn't running or
  cloudflared points at the wrong port. Confirm `curl http://127.0.0.1:7681` on the
  laptop returns HTML.
- **`cloudflared` exits immediately** → check outbound 443 isn't being deep-inspected;
  try again, and read its log line. Quick tunnels occasionally need a retry.
- **Can type nothing (read-only terminal)** → you missed the `-W` flag on `ttyd`.
- **Works on WiFi but not mobile data (or vice versa)** → that's a client-network issue,
  not Otter; the tunnel endpoint is the same for both.
- **URL changed after restart** → expected in Phase 1; move to Phase 2 for a stable one.

---

## Uninstall / stop

```bash
# Phase 1: just Ctrl-C both terminals.
# Phase 2:
sudo systemctl disable --now otter-ttyd otter-tunnel
sudo rm /etc/systemd/system/otter-ttyd.service /etc/systemd/system/otter-tunnel.service /etc/otter.env
sudo systemctl daemon-reload
sudo rm /usr/local/bin/ttyd /usr/local/bin/cloudflared
```

---

## Quick start (TL;DR for the laptop)

```bash
sudo wget -O /usr/local/bin/ttyd https://github.com/tsl0922/ttyd/releases/latest/download/ttyd.x86_64
sudo wget -O /usr/local/bin/cloudflared https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64
sudo chmod +x /usr/local/bin/ttyd /usr/local/bin/cloudflared
ttyd -i 127.0.0.1 -p 7681 -W -c myuser:'LONG-PASSPHRASE' bash &
cloudflared tunnel --url http://127.0.0.1:7681
# open the printed https URL on your phone, log in, Add to Home Screen
```
