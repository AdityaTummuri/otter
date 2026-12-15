# Power, Sleep & Lid-Close Management

By default, Linux laptops suspend when idle or when you close the lid, which powers down the Wi-Fi radio and drops `cloudflared`. This guide covers both temporary (`systemd-inhibit`) and persistent (`systemd-logind`) configurations for reliable remote access.

> **Thermal Warning:** Never leave a running laptop sealed inside a backpack or padded sleeve while plugged in with lid-close suspend disabled. Keep it on a hard, ventilated surface.

---

## 1. Temporary Session Override (`systemd-inhibit`)

When you only want to prevent idle/lid sleep during a single study or coding session without changing system files:

```bash
sudo systemd-inhibit \
  --what=handle-lid-switch:sleep:idle \
  --who="Otter" \
  --why="Keep remote tunnel alive while on AC power" \
  sleep infinity
```

Press `Ctrl+C` when you return to restore normal suspend behavior.

---

## 2. Persistent AC-Only Lid-Close Override (`systemd-logind`)

Configure `systemd-logind` so closing the lid **while plugged into AC power** keeps the laptop awake, while closing the lid **on battery** still suspends normally:

```bash
sudo mkdir -p /etc/systemd/logind.conf.d
sudo tee /etc/systemd/logind.conf.d/otter.conf >/dev/null <<'EOF'
[Login]
HandleLidSwitch=suspend
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
EOF

sudo systemctl restart systemd-logind
```

*Note: Restarting `systemd-logind` may log out active graphical desktop sessions—save open work first or reboot instead.*

### Turn Off the Built-In Screen While Running Headless

To save power and panel wear with the lid open or closed:
- **GNOME / KDE:** Set screen blank timeout to 1–2 minutes while disabling automatic suspend **on AC power**.
- **TTY / console:** `setterm --blank 1`

---

## 3. Desktop Environment Sleep Settings

Desktop environments (GNOME `gnome-settings-daemon`, KDE PowerDevil) can trigger idle suspend independently of `logind`:

- **GNOME:** Settings → Power → Automatic Suspend → **Plugged In: Off** (keep **On Battery: On**).
- **KDE Plasma:** System Settings → Power Management → Energy Saving → **On AC Power** → uncheck *Suspend session*.

---

## 4. Network Recovery After Wi-Fi Drops

Both [otter-ttyd.service](../systemd/otter-ttyd.service.tmpl) and [otter-tunnel.service](../systemd/otter-tunnel.service.tmpl) include:
- `After=network-online.target` and `Wants=network-online.target` so startup waits for Wi-Fi DHCP at boot.
- `Restart=always`, `RestartSec=5`, and `StartLimitIntervalSec=0` so `cloudflared` reconnects automatically after temporary campus Wi-Fi blips without hitting systemd's burst-restart limit.
