#!/bin/sh
# Install juan-bridge on a Linux + Hyprland computer.
# Usage (local bundle):   ./install.sh [name]
# Usage (hosted one-liner): curl -fsSL https://raw.githubusercontent.com/LyKhoris/juan-companion/main/install.sh | sh -s -- [name]
set -eu

NAME="${1:-$(hostname -s 2>/dev/null || hostname)}"
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd || pwd)
OS_RAW=$(uname -s)
ARCH_RAW=$(uname -m)

if [ "$OS_RAW" != "Linux" ]; then
  echo "This installer is for Linux + Hyprland (found $OS_RAW)." >&2
  exit 1
fi

case "$ARCH_RAW" in
  x86_64|amd64) ARCH=amd64 ;;
  arm64|aarch64) ARCH=arm64 ;;
  *) echo "Unsupported architecture: $ARCH_RAW" >&2; exit 1 ;;
esac

BIN=""
for candidate in \
  "$HERE/dist/juan-bridge-linux-$ARCH" \
  "$HERE/juan-bridge-linux-$ARCH" \
  "$HERE/juan-bridge"; do
  if [ -f "$candidate" ]; then BIN="$candidate"; break; fi
done

TMPDIR_FETCH=""
if [ -z "$BIN" ]; then
  BASE="${JUAN_BRIDGE_BASE:-https://raw.githubusercontent.com/LyKhoris/juan-companion/main}"
  URL="${BASE%/}/juan-bridge-linux-$ARCH"
  echo "Fetching $URL ..."
  TMPDIR_FETCH=$(mktemp -d)
  BIN="$TMPDIR_FETCH/juan-bridge"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL "$URL" -o "$BIN"
  elif command -v wget >/dev/null 2>&1; then
    wget -q -O "$BIN" "$URL"
  else
    echo "Need curl or wget to download the bridge." >&2
    exit 1
  fi
  chmod +x "$BIN"
fi

if [ -z "$BIN" ] || [ ! -f "$BIN" ]; then
  echo "Could not find the juan-bridge binary for linux/$ARCH." >&2
  echo "Run this from the extracted bundle, or set JUAN_BRIDGE_BASE to its download base URL." >&2
  exit 1
fi

BINDIR="$HOME/.local/bin"
mkdir -p "$BINDIR"
# Replace atomically: overwriting the running binary directly fails with
# "Text file busy", while renaming a fresh file over it is safe on Linux.
NEWBIN="$BINDIR/.juan-bridge.new.$$"
cp "$BIN" "$NEWBIN"
chmod 755 "$NEWBIN"
mv -f "$NEWBIN" "$BINDIR/juan-bridge"
[ -n "$TMPDIR_FETCH" ] && rm -rf "$TMPDIR_FETCH"
JB="$BINDIR/juan-bridge"

echo "Installed $JB"
"$JB" init --name "$NAME" || echo "(keeping existing config)"

# Autostart: no systemd. Lucid (Quickshell on Hyprland's Lua config) manages
# login apps natively in Settings > Startup, which reads lucid-startup.lua.
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
LUCID_MODE=0
if [ -d "$CONFIG_HOME/quickshell" ] || [ -f "$CONFIG_HOME/hypr/lucid-startup.lua" ] || command -v qs >/dev/null 2>&1; then
  LUCID_MODE=1
  echo "Lucid detected — its Settings > Startup list will handle launching at login (not systemd)."
else
  HYPR_CONF="${HYPRLAND_CONFIG:-$CONFIG_HOME/hypr/hyprland.conf}"
  LINE="exec-once = $BINDIR/juan-bridge serve"
  if [ -f "$HYPR_CONF" ]; then
    if grep -qF "$BINDIR/juan-bridge serve" "$HYPR_CONF"; then
      echo "Hyprland config already has the juan-bridge exec-once line."
    else
      printf '\n# Juan bridge companion\n%s\n' "$LINE" >> "$HYPR_CONF"
      echo "Added to $HYPR_CONF: $LINE"
    fi
  else
    echo "Hyprland config not found at $HYPR_CONF."
    echo "Add this line to your Hyprland config:"
    echo "  $LINE"
  fi
fi

# Start it right now without needing to log out of Hyprland.
if "$JB" status >/dev/null 2>&1; then
  echo "Bridge is already running."
else
  nohup "$JB" serve >/dev/null 2>&1 &
  echo "Started juan-bridge."
fi
echo "Waiting for the bridge to start..."
i=0
while [ "$i" -lt 20 ]; do
  if "$JB" status >/dev/null 2>&1; then break; fi
  i=$((i + 1))
  sleep 0.5
done

# App-menu shortcut for the local dashboard (works in wofi/rofi/fuzzel etc.).
APPS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
mkdir -p "$APPS_DIR"
cat > "$APPS_DIR/juan-bridge-ui.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Juan Bridge
Comment=Allow Juan to use this computer for a timed window
Exec=$BINDIR/juan-bridge ui
Terminal=false
Categories=Utility;
EOF
chmod 644 "$APPS_DIR/juan-bridge-ui.desktop"
echo "Dashboard shortcut installed: Juan Bridge (or run: juan-bridge ui)"

TS=""
if command -v tailscale >/dev/null 2>&1; then
  TS=$(command -v tailscale)
elif [ -x "/usr/bin/tailscale" ]; then
  TS="/usr/bin/tailscale"
fi
if [ -n "$TS" ]; then
  echo "Exposing the bridge to the tailnet on https port 8443 (never expose the dashboard port)..."
  SERVED=0
  if "$TS" serve --bg --https=8443 http://127.0.0.1:8477; then
    SERVED=1
  elif command -v sudo >/dev/null 2>&1; then
    if sudo -n "$TS" serve --bg --https=8443 http://127.0.0.1:8477 2>/dev/null; then
      SERVED=1
    elif ( : </dev/tty ) 2>/dev/null; then
      echo "Tailscale needs permission to publish the serve config; sudo may ask for your password once."
      if sudo "$TS" serve --bg --https=8443 http://127.0.0.1:8477; then
        SERVED=1
      fi
    fi
  fi
  if [ "$SERVED" != "1" ]; then
    echo "tailscale serve did not apply. Run this once in a terminal, then start pairing again:"
    echo "  sudo tailscale serve --bg --https=8443 http://127.0.0.1:8477"
    echo "  juan-bridge pair"
  fi
else
  echo "Tailscale CLI not found. Once Tailscale is installed and logged in, run:"
  echo "  sudo tailscale serve --bg --https=8443 http://127.0.0.1:8477"
fi

echo
echo "Starting pairing. Tell Juan the code below (it is one-time and expires in 10 minutes):"
echo
# The installer is run by the owner, so it may start pairing even from a launcher
# with no TTY. The CLI's own arm/pair commands keep their terminal check.
if ! PAIR_OUT=$(JUAN_BRIDGE_ALLOW_NONTTY=1 "$JB" pair 2>&1); then
  printf '%s\n' "$PAIR_OUT" >&2
  echo "Pairing could not start. Is the bridge running? Try: $JB status" >&2
  exit 1
fi
printf '%s\n' "$PAIR_OUT"
PAIR_LINE=$(printf '%s\n' "$PAIR_OUT" | sed -n 's/^[[:space:]]*Tell Juan: //p' | head -n 1)
if [ -n "$PAIR_LINE" ] && command -v wl-copy >/dev/null 2>&1; then
  if printf '%s' "$PAIR_LINE" | wl-copy 2>/dev/null; then
    echo "(pairing line copied to your clipboard — paste it to Juan)"
  fi
fi

if [ "$LUCID_MODE" = "1" ]; then
  SERVE_CMD="$BINDIR/juan-bridge serve"
  if grep -qF "$SERVE_CMD" "$CONFIG_HOME/hypr/lucid-startup.lua" 2>/dev/null; then
    echo
    echo "Lucid startup: already configured."
  else
    echo
    echo "One last click for Lucid: in Settings > Startup, choose 'Add another' and add:"
    echo "  $SERVE_CMD"
    if command -v wl-copy >/dev/null 2>&1; then
      if printf '%s' "$SERVE_CMD" | wl-copy 2>/dev/null; then
        echo "(copied to your clipboard)"
      fi
    fi
    echo "It will start with every Hyprland login from then on (until then, this session is already running)."
    if command -v qs >/dev/null 2>&1 && command -v hyprctl >/dev/null 2>&1; then
      qs ipc call -- settings show startup >/dev/null 2>&1 || true
    fi
  fi
fi
