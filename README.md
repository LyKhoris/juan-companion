# juan-bridge

The companion that runs on Ryan's and 32's computers so Juan can reach them
over the tailnet — but only when the owner approves.

- **One static binary, no runtime.** Go stdlib only, built for Linux (amd64 and
  arm64). Target desktops: Linux + Hyprland + Lucid.
- **Local only.** The API listens on `127.0.0.1:8477`; the local dashboard on
  `127.0.0.1:8478`. Nothing is exposed except through `tailscale serve` on HTTPS
  port `8443`, which is tailnet-only (never use Funnel).
- **Approval lives on the computer.** If it is not armed, every action asks
  with an interactive desktop notification first — on Lucid that is its own
  notification card with Allow once / Allow 15 min / Deny buttons — then a
  zenity/kdialog dialog if needed, then a Lucid notification + the local
  dashboard as fallback. The API requires a per-computer bearer token on top of
  the tailnet ACL.
- **No password is ever given to Juan.** Commands run as the login user with
  stdin closed and no TTY, so `sudo` cannot prompt. Root-only work needs a
  narrow `/etc/sudoers.d/...` allowlist (or helper) written by the owner.
- **Starts via Hyprland `exec-once`, not systemd.**

## Files

| Path | What it is |
| --- | --- |
| `main.go`, `server.go`, `config.go`, `files.go`, `exec.go`, `approve.go` | The companion source |
| `ui.html` / `ui.go` | The local dashboard (embedded into the binary) |
| `install.sh` | Linux + Hyprland installer: binary, `exec-once` line, `tailscale serve`, pairing code |
| `dist/` | Built Linux binaries and ready-to-copy `.tar.gz` bundles + `SHA256SUMS` (local, not backed up) |

## What the owner does (low-friction path)

From the extracted bundle:

```sh
tar -xzf juan-bridge-linux-amd64.tar.gz
cd juan-bridge-linux-amd64
./install.sh ryan-pc        # or 32-pc
```

Or as a hosted one-liner (once the bundles have a base URL):

```sh
curl -fsSL https://raw.githubusercontent.com/LyKhoris/juan-companion/main/install.sh | sh -s -- ryan-pc
```

The installer is the whole setup in one command:

1. copies the binary to `~/.local/bin/juan-bridge`,
2. creates the config (`~/.config/juan-bridge/config.json`) if missing,
3. registers startup without systemd:
   - **Lucid detected** (`~/.config/quickshell`, `~/.config/hypr/lucid-startup.lua`
     or `qs` on PATH): copies `~/.local/bin/juan-bridge serve` to the clipboard,
     opens Lucid **Settings → Startup** and asks for one paste into
     “Add another” (Lucid writes `~/.config/hypr/lucid-startup.lua` itself).
   - plain Hyprland: appends `exec-once = ~/.local/bin/juan-bridge serve` to
     `hyprland.conf` (idempotent),
4. starts the bridge now with `nohup` so no logout is needed,
5. installs a `Juan Bridge` `.desktop` shortcut that runs `juan-bridge ui`,
6. runs `tailscale serve --bg --https=8443 http://127.0.0.1:8477` (and falls
   back to `sudo` once if Tailscale refuses the serve config),
7. starts pairing and prints a one-time **pairing code** and URL. Pairing works
   from the installer even without a TTY, and the `Tell Juan:` line is copied
   to the clipboard when `wl-copy` is available.

Then tell Juan the URL and code (for example: *pair ryan at
https://ryan-pc.your-tailnet.ts.net:8443 with code ABCD-EFGH-JKLM*). Juan calls
`computers.pair`; the code works once and expires in 10 minutes. The token is
saved in `.keys/computers.json` (mode 600) and never shown again.

Tailscale requirements on the computer: Tailscale installed and logged into the
tailnet, MagicDNS and HTTPS certificates enabled for the tailnet, and **the
tailscale ACL must only allow Juan's identity to reach tcp:8443 on this
computer**. On the computer side, `tailscale serve` does not open a LAN port.

## CLI

```text
juan-bridge init --name <name>   create config once
juan-bridge serve                run the bridge (Hyprland exec-once uses this)
juan-bridge pair                 one-time code + URL, prints "tell Juan ..."
juan-bridge arm [15m|1h|30]      arm a timed window (requires a real terminal)
juan-bridge disarm               close the window
juan-bridge status               running? paired? armed? dashboard URL
juan-bridge ui                   open the local dashboard in a browser
juan-bridge version
```

Config: `~/.config/juan-bridge/config.json`. State/audit:
`~/.local/state/juan-bridge/audit.log`. In tests/dev, set
`JUAN_BRIDGE_CONFIG_DIR` to put both in one directory.

## Local dashboard

`http://127.0.0.1:8478/` (never proxy this port with `tailscale serve`):

- armed status, **Allow 15 minutes**, **Allow 1 hour**, **Disarm**
- pending approval cards with Allow once / Allow 15 minutes / Deny
- pairing code display and **Start pairing**
- last 50 audit entries

The dashboard uses a custom `X-Juan-Bridge-Admin` header and rejects
cross-origin requests, so web pages in the browser cannot arm the bridge. The
admin API is on a separate loopback port from the tailnet-served API.

## API (127.0.0.1:8477, served by `tailscale serve` on HTTPS 8443)

All endpoints except `/v1/pair` require `Authorization: Bearer <token>`.

| Endpoint | Body | Notes |
| --- | --- | --- |
| `POST /v1/pair` | `{"code":"ABCD-..."}` | one-time pairing; returns token once |
| `GET /v1/health` | — | reachability + armed status, no approval needed |
| `GET /v1/status` | — | approval-gated unless armed |
| `POST /v1/exec` | `{"command","cwd","timeout_sec"}` | approval-gated; stdin closed, no TTY; output capped |
| `POST /v1/read` | `{"path"}` | approval-gated; deny-list enforced |
| `POST /v1/write` | `{"path","content","mkdirs"}` | approval-gated; deny-list enforced |

Blocked by default for `read`/`write`: `~/.ssh`, `~/.gnupg`, `~/.aws`, cloud
credentials, keyrings, keychains, browser profiles, password managers, plus the
bridge's own config/audit directory. `exec` runs as the user and is **not**
path-filtered; prefer the file tools for files, and never pass secrets in a
command line (it appears in the dialog, audit log, and conversation).

## Approval details

- **Interactive notification first:** asks the notification server for
  capabilities; when it supports `actions` (Lucid does), sends a libnotify
  notification with `Allow once / Allow 15 min / Deny` actions via
  `notify-send --action=...` and waits for the chosen action. Works inside
  Lucid's own Material notification cards.
- If the notification server does not support actions, falls back to zenity /
  kdialog. If neither is usable, sends a plain Lucid/desktop notification and
  opens the local dashboard in the browser. Pending requests stay visible in
  the dashboard for 180 seconds; timeout = deny.
- Arming is in memory only: a restart or disarm closes it. `arm`/`pair` refuse
  to run when stdin is not a real terminal, as a speed bump against a bridge
  command arming itself. This is not a hard OS boundary (a process running as
  the same user is still the same user).
- One approval prompt at a time; pending requests appear in the dashboard.
- Audit entries: time, action, summary (command/path), decision, ok, duration,
  error. No file contents.

## Build

```sh
export PATH=$HOME/.local/opt/go/bin:$PATH
go vet ./...
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags "-s -w" -o dist/juan-bridge-linux-amd64 .
CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -trimpath -ldflags "-s -w" -o dist/juan-bridge-linux-arm64 .
```
