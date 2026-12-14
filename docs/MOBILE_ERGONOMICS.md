# Mobile Ergonomics Guide

Running a Linux shell on a smartphone screen is much smoother once you install Otter as a full-screen web app, use a programmer-friendly soft keyboard, and lean on `tmux` session persistence.

---

## 1. Install as a Full-Screen App (PWA / Add to Home Screen)

Removing the browser URL bar gives you ~15% more terminal rows and prevents accidental pull-to-refresh gestures from killing your session.

- **Android (Chrome / Brave / Edge):**
  1. Open your Otter URL (`https://...trycloudflare.com` in Phase 1, or `https://term.<yourdomain>` in Phase 2).
  2. Sign in and wait for the terminal prompt to load.
  3. Tap the **⋮** menu → **Add to Home screen** (or **Install app**).
  4. Launch from your home screen icon for a distraction-free, full-screen terminal.
- **iOS / iPadOS (Safari):**
  1. Open your Otter URL in Safari and sign in.
  2. Tap the **Share** icon → **Add to Home Screen**.
  3. Note: In Phase 1, the `.trycloudflare.com` URL changes on every restart, so wait until Phase 2 (stable custom domain) before saving a permanent home screen icon.

---

## 2. Mobile Terminal Keyboards (Getting `Ctrl`, `Esc`, `Tab`, Arrows)

Standard phone keyboards hide `Ctrl`, `Esc`, `Tab`, `|`, `~`, and arrow keys.

- **Android (Recommended):**
  - **Unexpected Keyboard** (open source, lightweight): swipe from corner keys to type `Ctrl`, `Alt`, `Esc`, `Tab`, arrows, and symbols cleanly without crowding the screen.
  - **Hacker's Keyboard**: full desktop-style 5-row layout in landscape mode.
- **iOS:**
  - **iOS default keyboard** lacks `Ctrl`/`Esc` — use **ttyd's built-in on-screen touch gestures** or an external Bluetooth keyboard, or use **Blink / Termius** only if you also keep a browser for web apps.
  - Tip in `bash` / `vim`: if you lack `Esc`, `Ctrl+[` sends Escape (`0x1b`).

---

## 3. Essential `tmux` Controls on Mobile

Otter launches `tmux` with [`templates/tmux.conf`](../templates/tmux.conf), which enables `mouse on`, `history-limit 10000`, and `escape-time 0`.

| Action | How to Do It on a Phone |
| :--- | :--- |
| **Scroll terminal history** | Swipe/drag up or down directly in the terminal (`mouse on` enters copy-mode automatically). Tap `q` to exit scrollback. |
| **Reconnect after phone sleep** | Simply refresh the browser tab; `tmux new-session -A -s otter` reattaches to your exact running processes. |
| **New tmux window** | Press `Ctrl+b` then `c` |
| **Switch windows** | Press `Ctrl+b` then `n` (next) / `p` (previous), or tap the window name in the bottom status bar |
| **Split pane vertically / horizontally** | `Ctrl+b` then `%` (vertical) or `"` (horizontal) |
| **Zoom / unzoom active pane** | `Ctrl+b` then `z` (great for reading wide output on a phone) |

---

## 4. Tips for Narrow Screens

- Rotate to **landscape** when reading `git diff`, `htop`, or logs.
- Keep shell prompts short (e.g., avoid multi-line right-aligned prompts that wrap awkwardly on 45-column phone viewports).
- Pinch-to-zoom inside `xterm.js` adjusts font size on most mobile browsers; you can also adjust font size in `ttyd` URL parameters if needed.
