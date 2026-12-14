# Otter

**Otter** turns a Linux laptop sitting behind restrictive NAT or stateful campus/corporate firewalls into a remotely accessible terminal—and optionally a full browser-based VS Code IDE—reachable securely from a smartphone over mobile data.

It achieves this **without** a public IP address, **without** router port forwarding, **without** opening any inbound firewall ports, and **without** installing a VPN client on your phone.

---

## Table of Contents

1. [Core Problem & Network Principle](#1-core-problem--network-principle)
2. [System Architecture & Graphical Diagrams](#2-system-architecture--graphical-diagrams)
3. [Protocol Stack & Data Flow Deep Dive](#3-protocol-stack--data-flow-deep-dive)
4. [Security Model & Defense-in-Depth](#4-security-model--defense-in-depth)
5. [Component Breakdown](#5-component-breakdown)
6. [Deployment Modes & Lifecycle](#6-deployment-modes--lifecycle)
7. [Campus Network Edge Cases & Engineering Notes](#7-campus-network-edge-cases--engineering-notes)
8. [Quick Reference](#8-quick-reference)

---

## 1. Core Problem & Network Principle

Campus, dormitory, and corporate Wi-Fi networks typically place client devices behind:

- **Carrier-Grade NAT (CGNAT) / Asymmetric NAT:** Your laptop has an RFC 1918 private IP (e.g., `10.x.x.x` or `172.16.x.x`) with no 1:1 inbound mapping from the public internet.
- **Stateful Ingress Firewalls:** All unsolicited inbound TCP/UDP connections (`SYN` packets from outside) are silently dropped at the border gateway.
- **Client Isolation (AP Isolation):** Peer-to-peer traffic between devices on the same Wi-Fi SSID is blocked.
- **Restrictive Egress Rules:** Non-standard outbound ports (such as SSH on `TCP/22` or WireGuard on `UDP/51820`) are often blocked, leaving only standard web egress (`TCP/443`, and occasionally `UDP/443`).

### Why Outbound Tunneling Is the Only Viable Topology

Instead of trying to reach *into* the laptop, Otter inverts the connection direction:

1. **The laptop dials outbound** to a globally anycasted public relay (Cloudflare's edge network) over standard encrypted HTTPS/TLS (`TCP/443` via HTTP/2, or `UDP/7844` via QUIC where permitted).
2. The campus stateful firewall records this as an ordinary outbound TLS session and keeps the NAT translation state open via periodic keepalives.
3. **Your phone connects** over mobile data (4G/5G) to the public HTTPS hostname hosted on Cloudflare's edge.
4. Cloudflare's edge authenticates the user via Zero Trust (Cloudflare Access) and splices the phone's HTTPS/WebSocket stream onto the already-established outbound tunnel terminating at `cloudflared` on the laptop.
5. `cloudflared` forwards decrypted traffic exclusively over the host's loopback interface (`127.0.0.1`) to `ttyd` (web terminal) or `code-server` (browser IDE).

---

## 2. System Architecture & Graphical Diagrams

### 2.1 High-Level Network & NAT Traversal Topology

```mermaid
flowchart LR
    subgraph Client ["Mobile Client (4G / 5G / External Wi-Fi)"]
        Phone["Phone Browser or PWA\n(xterm.js / VS Code UI)"]
    end

    subgraph Edge ["Cloudflare Global Anycast Edge"]
        DNS["Authoritative DNS\n(Proxied CNAME)"]
        Access["Cloudflare Zero Trust Access\n(Email OTP / IdP Auth + JWT)"]
        TunnelEdge["Cloudflare Tunnel Terminus\n(Anycast PoP)"]
    end

    subgraph Campus ["Campus / Corporate Network Boundary"]
        FW["Stateful Firewall + NAT\nBlocks ALL Inbound SYN\nAllows Outbound TCP 443"]
    end

    subgraph Laptop ["Linux Laptop (Behind NAT)"]
        CFD["cloudflared Daemon\n(4x Outbound HA Connections)"]
        Loopback["Loopback Interface\n127.0.0.1 Only (No LAN Exposure)"]
        TTYD["ttyd Server\n127.0.0.1:7681"]
        CS["code-server (Optional)\n127.0.0.1:8080"]
        TMUX["tmux Session Manager"]
        Shell["Login Shell (bash / zsh)"]
    end

    Phone -- "1. HTTPS + WSS (TLS 1.3, Port 443)" --> DNS
    DNS --> Access
    Access -- "2. Validated CF_Authorization JWT" --> TunnelEdge
    CFD -- "0. Persistent Outbound TLS Tunnel\n(HTTP/2 TCP 443 or QUIC UDP 7844)" --> FW
    FW -- "Allowed Egress" --> TunnelEdge
    TunnelEdge -. "3. Multiplexed Stream Back Over Outbound Tunnel" .-> CFD
    CFD --> Loopback
    Loopback -- "term.domain" --> TTYD
    Loopback -- "ide.domain" --> CS
    TTYD -- "forkpty()" --> TMUX
    TMUX --> Shell
    CS -- "Integrated Terminal + LSP" --> Shell
```

### 2.2 End-to-End Request & Authentication Sequence

```mermaid
sequenceDiagram
    autonumber
    participant Phone as Phone Browser
    participant CFEdge as Cloudflare Edge + Access
    participant CFD as cloudflared (Laptop)
    participant TTYD as ttyd (127.0.0.1:7681)
    participant PTY as tmux / bash PTY

    Note over CFD,CFEdge: Laptop Boot / Daemon Startup
    CFD->>CFEdge: Dial outbound TLS 1.3 (HTTP/2 on 443 or QUIC on 7844)
    CFEdge-->>CFD: Register Tunnel ID across 4 HA edge connections

    Note over Phone,PTY: Phone Connection Flow
    Phone->>CFEdge: GET https://term.yourdomain.com
    CFEdge-->>Phone: 302 Redirect to Cloudflare Access Login (No valid JWT cookie)
    Phone->>CFEdge: Submit email + One-Time PIN (OTP)
    CFEdge-->>Phone: Set-Cookie: CF_Authorization (Signed RS256 JWT) + 302 back
    Phone->>CFEdge: GET https://term.yourdomain.com (with CF_Authorization cookie)
    CFEdge->>CFEdge: Verify JWT signature, expiry, and email policy
    CFEdge->>CFD: Proxy request + Cf-Access-Jwt-Assertion header over tunnel
    CFD->>TTYD: HTTP GET http://127.0.0.1:7681/
    TTYD-->>CFD: 401 Unauthorized (HTTP Basic Auth Challenge)
    CFD-->>Phone: 401 Unauthorized
    Phone->>CFEdge: Retry with Basic Auth credentials
    CFEdge->>CFD: Forward authenticated request
    CFD->>TTYD: Forward to 127.0.0.1:7681
    TTYD-->>Phone: 200 OK (xterm.js HTML/JS bundle)

    Note over Phone,PTY: Interactive Terminal WebSocket Session
    Phone->>CFEdge: WSS Upgrade (wss://term.yourdomain.com/ws)
    CFEdge->>CFD: Tunnel WebSocket frames
    CFD->>TTYD: WS Upgrade -> http://127.0.0.1:7681/ws
    TTYD->>PTY: forkpty() -> attach tmux session
    Phone->>PTY: Keystrokes (Binary WS frames)
    PTY-->>Phone: ANSI/VT100 stdout/stderr (Binary WS frames)
```

### 2.3 Local Process Supervision & Socket Isolation (Laptop Internals)

```mermaid
flowchart TB
    subgraph Systemd ["systemd Service Manager"]
        Env["/etc/otter.env (chmod 0600)\nTTYD_CRED & Runtime Vars"]
        SvcTTYD["otter-ttyd.service\nAfter=network-online.target"]
        SvcCS["otter-code-server.service (Optional)\nAfter=network-online.target"]
        SvcCFD["otter-tunnel.service\nAfter=otter-ttyd.service"]
    end

    subgraph NetworkNS ["Host Network Stack"]
        NIC["wlan0 / eth0\n(Private IP: 10.x.x.x)\nNO Listening Ports"]
        LO["lo (127.0.0.1)\nPorts 7681 & 8080\nLoopback-Only"]
    end

    subgraph Runtime ["User-Space Execution"]
        CFDProc["cloudflared tunnel run otter\nReads ~/.cloudflared/config.yml + cert/credentials"]
        TTYDProc["ttyd -i 127.0.0.1 -p 7681 -W"]
        CSProc["code-server --bind-addr 127.0.0.1:8080"]
        PTYProc["tmux -> bash/zsh\nSurvives mobile network drops"]
    end

    Env --> SvcTTYD
    SvcTTYD --> TTYDProc
    SvcCS --> CSProc
    SvcCFD --> CFDProc
    CFDProc <-- "Outbound Only" --> NIC
    CFDProc <-- "Ingress Routing" --> LO
    LO <--> TTYDProc
    LO <--> CSProc
    TTYDProc <--> PTYProc
```

### 2.4 Phase Progression Architecture

```mermaid
stateDiagram-v2
    [*] --> Phase1: Quick Proof of Concept
    Phase1: Phase 1 - Quick Tunnel\nEphemeral *.trycloudflare.com URL\nManual CLI start + Basic Auth
    Phase2: Phase 2 - Durable Service\nCustom Domain + Cloudflare Access\nsystemd auto-start + tmux persistence
    Phase3: Phase 3 - Full Cloud IDE\ncode-server on 127.0.0.1:8080\nMulti-ingress routing (term + ide)

    Phase1 --> Phase2: Register/configure domain + Zero Trust policy
    Phase2 --> Phase3: Install code-server + add ingress rule
```

---

## 3. Protocol Stack & Data Flow Deep Dive

### 3.1 Physical & Logical Packet Path (ASCII Block Diagram)

```text
+-----------------------+       +-------------------------------+       +-------------------------------+
|     MOBILE PHONE      |       |      CLOUDFLARE ANYCAST       |       |         LINUX LAPTOP          |
|   (4G / 5G Network)   |       |        EDGE DATA CENTER       |       |     (Behind Campus NAT)       |
+-----------------------+       +-------------------------------+       +-------------------------------+
|                       |       |                               |       |                               |
|  [Browser / PWA UI]   |       |  [Cloudflare Access Gateway]  |       |  [bash / zsh inside tmux]     |
|   xterm.js / VS Code  |       |   - Evaluates Email / IdP     |       |   - Interactive PTY session   |
|          |            |       |   - Mints CF_Authorization    |       |          ^                    |
|          v            |       |          |                    |       |          | forkpty()          |
|  [WebSocket Client]   |       |          v                    |       |          v                    |
|   WSS / HTTPS Stream  |       |  [Argo Tunnel Mux / Edge]     |       |  [ttyd / code-server]         |
|          |            |       |   - Maps hostname -> TunnelID |       |   - Bound ONLY to 127.0.0.1   |
|          v            |       |   - Terminates client TLS 1.3 |       |   - Port 7681 (ttyd)          |
|  [TLS 1.3 + TCP/443]  |       |          |                    |       |   - Port 8080 (code-server)   |
|          |            |       |          |                    |       |          ^                    |
+----------|------------+       +----------|--------------------+       +----------|--------------------+
           |                               |                                       |
           |    Public Internet            |       Campus Firewall + NAT           |
           |    HTTPS / WSS (TCP 443)      |   +---------------------------+       |  Loopback (lo)
           +------------------------------>|   |  OUTBOUND ONLY ALLOWED    |<------+  Plain HTTP / WS
                                           |   |  Inbound SYN -> DROPPED   |       |  (Never leaves host)
                                           |   |  Outbound 443 -> ALLOWED  |       |
                                           |   +---------------------------+       |
                                           |               ^                       |
                                           |               |                       |
                                           |   [Persistent Outbound Tunnel]        |
                                           +---(HTTP/2 TCP 443 or QUIC UDP 7844)---+
                                                           ^
                                                           |
                                                   [cloudflared daemon]
                                            4x HA Connections to 2 Edge PoPs
```

### 3.2 How Terminal Keystrokes Traverse the Stack

1. **Keypress Capture (`xterm.js`):** When you tap a character or special key on the phone's virtual keyboard, `xterm.js` translates the DOM keyboard event into raw UTF-8 or VT100/ANSI escape sequences (e.g., `Ctrl+C` becomes `0x03`, Up Arrow becomes `\x1b[A`).
2. **WebSocket Framing (`libwebsockets` protocol):** `xterm.js` prefixes the payload with `ttyd`'s 1-byte message opcode (`0x30` / `'0'` for terminal input; `'1'` for terminal resize events with JSON `{columns, rows}`) and sends a binary WebSocket frame over `wss://`.
3. **Edge Decryption & Tunnel Multiplexing:** Cloudflare's edge PoP terminates the client's TLS 1.3 session, validates the `CF_Authorization` cookie, and encapsulates the WebSocket payload inside an internal multiplexed stream (Cap'n Proto / HTTP/2 or QUIC stream) directed down one of the 4 active `cloudflared` tunnel connections.
4. **Local Loopback Proxy:** `cloudflared` on the laptop receives the stream, unwraps the frame, and writes it to its local TCP socket connected to `http://127.0.0.1:7681/ws`. Because this leg never touches `wlan0`/`eth0`, it cannot be sniffed on the campus Wi-Fi LAN.
5. **PTY Injection (`forkpty`):** `ttyd` strips the opcode byte and calls `write(pty_master_fd, buf, len)`. The Linux kernel's TTY line discipline processes special control bytes (`VINTR` -> `SIGINT` for `0x03`), delivers bytes to the slave PTY (`/dev/pts/N`), and `tmux`/`bash` reads them on `stdin`.
6. **Output Return Path:** Process output written to `stdout`/`stderr` flows in reverse through the PTY master -> `ttyd` (`'0'` + raw ANSI bytes) -> `cloudflared` -> Cloudflare Edge -> Phone `xterm.js` canvas renderer.

---

## 4. Security Model & Defense-in-Depth

Otter exposes an interactive shell on your personal machine to the public internet via a relay. Security relies on **four strict concentric rings**:

```text
+-------------------------------------------------------------------------+
| RING 1: CLOUDFLARE ZERO TRUST EDGE (Pre-Tunnel Gate)                    |
|  - Unauthenticated requests NEVER traverse the tunnel to your laptop.   |
|  - Access policy restricts entry to allowlisted email(s) / IdP.         |
|  - DDoS mitigation, rate limiting, and TLS 1.3 edge termination.        |
+-------------------------------------------------------------------------+
    |
    v  (Valid CF_Authorization JWT required)
+-------------------------------------------------------------------------+
| RING 2: OUTBOUND TUNNEL CRYPTOGRAPHY (cloudflared)                      |
|  - Tunnel credentials (~/.cloudflared/<UUID>.json) authenticate daemon. |
|  - All tunnel traffic is encrypted end-to-edge over TLS 1.3.            |
|  - Host firewall remains closed; zero open TCP/UDP ports on LAN/WAN.    |
+-------------------------------------------------------------------------+
    |
    v  (Routed by strict ingress hostname allowlist + catch-all 404)
+-------------------------------------------------------------------------+
| RING 3: LOOPBACK-ONLY SOCKET BINDING (127.0.0.1)                        |
|  - ttyd (-i 127.0.0.1) and code-server (--bind-addr 127.0.0.1:8080)     |
|    NEVER bind to 0.0.0.0 or the Wi-Fi interface.                        |
|  - Peers on the same campus Wi-Fi cannot connect to 7681 or 8080.       |
+-------------------------------------------------------------------------+
    |
    v  (Localhost HTTP/WS forwarding)
+-------------------------------------------------------------------------+
| RING 4: APPLICATION AUTH & OS PRIVILEGE ISOLATION                       |
|  - Second factor: ttyd HTTP Basic Auth (-c user:pass) or code-server    |
|    hashed password.                                                     |
|  - Secrets stored in root-owned /etc/otter.env (mode 0600).             |
|  - Optional dedicated low-privilege OS user (non-passwordless sudo).    |
+-------------------------------------------------------------------------+
```

### Critical Security Rules

- **Never bind to `0.0.0.0`:** Always verify with `ss -tulpn` that `7681` and `8080` listen strictly on `127.0.0.1`.
- **Command-line credential exposure caveat:** Passing `-c user:pass` directly in `ExecStart` exposes credentials in `/proc/<pid>/cmdline` to other local OS users on multi-user systems. On shared systems, use a dedicated service user with `ProtectProc=invisible` in systemd, or rely on Cloudflare Access JWT validation / `code-server` config file hashing.
- **Keep catch-all 404 in `cloudflared` ingress:** Always terminate the `ingress:` list in `~/.cloudflared/config.yml` with `- service: http_status:404` so unmapped hostnames are rejected.
- **Network Acceptable Use Policy (AUP):** While outbound TLS on port 443 is technically permitted by firewall rules, bypassing institutional network segmentation or remote-access policies may violate your campus/corporate AUP. Verify local policy before persistent deployment.

---

## 5. Component Breakdown

| Component | Role | Listening / Transport | Key Flags / Config |
| :--- | :--- | :--- | :--- |
| **`ttyd`** | C-based web terminal (`libwebsockets` + `xterm.js`) spawning a PTY | `127.0.0.1:7681` (HTTP/WS) | `-i 127.0.0.1 -p 7681 -W -c user:pass` (`-W` enables write mode) |
| **`tmux`** *(Recommended)* | Terminal multiplexer keeping shells alive across mobile disconnects | Local UNIX socket | `tmux new-session -A -s otter` |
| **`cloudflared`** | Outbound tunnel daemon connecting local ports to Cloudflare Anycast | Outbound `TCP/443` (HTTP/2) or `UDP/7844` (QUIC) | `tunnel run otter` (use `--protocol http2` on UDP-blocked Wi-Fi) |
| **Cloudflare Access** | Zero Trust identity-aware proxy gating public tunnel hostnames | Cloudflare Edge (TLS 1.3) | Self-hosted app on `term.<domain>` / `ide.<domain>` |
| **`code-server`** *(Phase 3)* | Browser-hosted VS Code IDE with integrated terminal & extensions | `127.0.0.1:8080` (HTTP/WS) | Password configured in `~/.config/code-server/config.yaml` |
| **`systemd`** | Process supervision, boot auto-start, and crash recovery | OS init (`multi-user.target`) | `Restart=always`, `EnvironmentFile=/etc/otter.env` (`0600`) |

---

## 6. Deployment Modes & Lifecycle

Otter is structured into three progressive deployment tiers:

1. **Phase 1 — Quick Tunnel (Validation & Ad-Hoc Use):**
   - Zero accounts or domain names required.
   - Runs `ttyd` and `cloudflared tunnel --url http://127.0.0.1:7681` interactively.
   - Generates an ephemeral `https://<random-words>.trycloudflare.com` URL that resets whenever `cloudflared` restarts.
2. **Phase 2 — Durable Production Tunnel (Stable URL + Zero Trust + Boot Persistence):**
   - Uses a named Cloudflare Tunnel (`otter`) bound to a custom subdomain (`term.<yourdomain.com>`).
   - Protected by Cloudflare Access (email OTP or OAuth) *plus* `ttyd` authentication.
   - Managed as `systemd` units (`otter-ttyd.service`, `otter-tunnel.service`) with `tmux` session persistence and `0600` credential files.
3. **Phase 3 — Browser IDE Upgrade (`code-server`):**
   - Adds or swaps `ttyd` for `code-server` on `127.0.0.1:8080`.
   - Allows full file browsing, Git diffs, LSP IntelliSense, and integrated terminals from a phone or tablet—either replacing `term.<domain>` or running concurrently on `ide.<domain>` via `cloudflared` multi-ingress routing.

---

## 7. Campus Network Edge Cases & Engineering Notes

- **UDP Blocked on Campus Wi-Fi (`QUIC` failure):** By default, `cloudflared` attempts to establish tunnels via QUIC over `UDP/7844`. Many university firewalls drop all outbound UDP except DNS (`53`). Configuring `protocol: http2` in `~/.cloudflared/config.yml` (or passing `--protocol http2`) forces `cloudflared` over standard `TCP/443`, making it indistinguishable from normal HTTPS browsing.
- **TLS Deep Packet Inspection (DPI):** If the network performs MITM TLS inspection using an institutional root CA, `cloudflared` certificate pinning against Cloudflare's edge will intentionally fail and terminate. Check `journalctl -u otter-tunnel` for x509/TLS verification errors.
- **Laptop Lid-Close / Idle Suspend:** Linux laptops suspend by default when idle or when the lid closes, which drops Wi-Fi and terminates the tunnel. For headless/remote operation while plugged in, configure `systemd-logind` (`HandleLidSwitchExternalPower=ignore`) or run with `systemd-inhibit`.
- **Mobile Roaming & Session Drops:** Mobile browsers suspend background tabs and switch between cell towers / Wi-Fi. Running `tmux new-session -A -s otter` inside `ttyd` guarantees your running builds, editors, and shells survive disconnects intact.
- **systemd Network Ordering:** Use `After=network-online.target` and `Wants=network-online.target` (rather than `network.target` alone) along with `StartLimitIntervalSec=0` and `RestartSec=5` so the tunnel waits for DHCP/Wi-Fi association at boot and recovers cleanly after Wi-Fi drops.

---

## 8. Quick Reference

### Verify Local Loopback Isolation
```bash
ss -tulpn | grep -E '7681|8080'
# Expected: ONLY 127.0.0.1:7681 (and/or 127.0.0.1:8080)
```

### Verify Local Terminal Endpoint Before Tunneling
```bash
curl -I http://127.0.0.1:7681
# Expected: HTTP/1.1 401 Unauthorized (if -c auth is enabled) or 200 OK
```

### Inspect Live Tunnel & Terminal Logs
```bash
sudo journalctl -u otter-ttyd -u otter-tunnel -f
```
