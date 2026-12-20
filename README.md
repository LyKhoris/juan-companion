# juan-companion

Small local companion that lets Juan reach this computer through the tailnet,
with approval on this computer. For Linux + Hyprland (Lucid-aware).

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/LyKhoris/juan-companion/main/install.sh \
  | JUAN_BRIDGE_BASE=https://raw.githubusercontent.com/LyKhoris/juan-companion/main \
    sh -s -- <your-pc-name>
```

The installer copies `juan-bridge` to `~/.local/bin/`, creates its config,
starts it now, registers startup (via Lucid Settings > Startup when Lucid is
detected), runs

```sh
tailscale serve --bg --https=8443 http://127.0.0.1:8477
```

and prints a one-time pairing code (valid 10 minutes). Give the URL and code to
Juan.

- API: `127.0.0.1:8477` (only reach it through `tailscale serve` on HTTPS 8443).
- Local dashboard: `127.0.0.1:8478` (never expose it with tailscale serve).
- `juan-bridge arm 15m`, `juan-bridge disarm`, `juan-bridge status`,
  `juan-bridge ui`.

Binaries and `SHA256SUMS` are in this repository. Source lives in the private
household repository.
