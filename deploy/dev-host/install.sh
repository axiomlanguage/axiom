#!/usr/bin/env bash
# Axiom editor dev (deploy/README.md, "The dev editor"): install the dev host as systemd user units
# on this machine (qa-pc). Idempotent. Writes axiom-dev.service (the editor of the newest `main` on
# 127.0.0.1:$PORT, serving its own checkout of the repository), axiom-dev-update.service and its
# timer (every 5 minutes: newest main), copies run.sh and update.sh next to the checkout and runs
# the first update, which builds the binary and can take some minutes.
#
#   deploy/dev-host/install.sh
#
# The installed scripts are copies: run this again after changing them.
set -euo pipefail
umask 077
here="$(cd "$(dirname "$0")" && pwd)"
home="${AXIOM_DEV_HOME:-$HOME/.local/share/dotnaos/axiom-dev}"
units="$HOME/.config/systemd/user"
port="${PORT:-18351}"
mkdir -p "$home/bin" "$units"
install -m 0700 "$here/run.sh" "$here/update.sh" "$home/bin/"
path="$HOME/.cargo/bin"
for tool in git curl flock nix; do
  found="$(command -v "$tool" || true)"
  [[ -z "$found" ]] || path="$path:$(dirname "$found")"
done
path="$path:/run/current-system/sw/bin:/usr/bin:/bin"

cat > "$units/axiom-dev.service" <<UNIT
# Axiom editor dev (DotNaos/axiom deploy/README.md). Written by deploy/dev-host/install.sh.
[Unit]
Description=Axiom editor dev (newest main, serves its own checkout)
After=network-online.target

[Service]
Environment=PATH=$path
Environment=AXIOM_DEV_HOME=$home
Environment=PORT=$port
EnvironmentFile=-$home/hosts.env
ExecStart=$home/bin/run.sh
Restart=always
RestartSec=5
NoNewPrivileges=true
PrivateTmp=true

[Install]
WantedBy=default.target
UNIT
cat > "$units/axiom-dev-update.service" <<UNIT
# Axiom editor dev: follow main (DotNaos/axiom deploy/README.md). Written by deploy/dev-host/install.sh.
[Unit]
Description=Axiom editor dev: build the newest main and restart on a new binary
After=network-online.target

[Service]
Type=oneshot
Environment=PATH=$path
Environment=AXIOM_DEV_HOME=$home
Environment=PORT=$port
ExecStart=$home/bin/update.sh
TimeoutStartSec=3600
Nice=15
UNIT
cat > "$units/axiom-dev-update.timer" <<UNIT
# Axiom editor dev: look at main every 5 minutes. Written by deploy/dev-host/install.sh.
[Unit]
Description=Axiom editor dev: check main every 5 minutes

[Timer]
OnBootSec=3min
OnUnitActiveSec=5min

[Install]
WantedBy=timers.target
UNIT
systemctl --user daemon-reload
systemctl --user enable --quiet axiom-dev.service
systemctl --user enable --quiet --now axiom-dev-update.timer
echo "units written; first update (build) starts now"
PATH="$path" AXIOM_DEV_HOME="$home" PORT="$port" "$home/bin/update.sh"
