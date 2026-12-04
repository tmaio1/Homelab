#!/usr/bin/env bash
# Rebuild ThinLinux from this repo, plus a backup archive for the data.
# Run as trevor on a fresh Arch install, from inside the cloned repo:
#   ./setup.sh ~/thinlinux-2026-12-03_0330.tar.gz
# The archive is optional; without it the services start empty.
set -euo pipefail

REPO="$(cd "$(dirname "$0")" && pwd)"
HOME_DIR=/home/trevor
BACKUP="${1:-}"

# Services to deploy. Each name is a folder in services/ and in ~.
# Adding a service: add its folder, add its name here, commit, push.
SERVICES=(homeassistant adguard uptime-kuma movie-suggester)

sudo -v   # ask for the sudo password once, up front

echo "== Packages"
sudo pacman -Syu --needed - < "$REPO/host/packages.txt"

echo "== Hostname and time zone (time zone before timers, or 03:30 means UTC)"
sudo hostnamectl set-hostname ThinLinux
sudo timedatectl set-timezone America/New_York

echo "== Firewall (zone files go in before firewalld starts)"
sudo install -m 644 "$REPO"/host/firewalld/*.xml /etc/firewalld/zones/
sudo systemctl enable --now firewalld

echo "== Base services"
sudo systemctl enable --now docker avahi-daemon tailscaled sshd
sudo usermod -aG docker trevor

echo "== Scripts and systemd units"
sudo install -m 755 "$REPO"/host/bin/* /usr/local/bin/
sudo install -m 644 "$REPO"/host/systemd/* /etc/systemd/system/
sudo systemctl daemon-reload

echo "== Secret files (examples copied only if the real file is missing)"
for f in thinlinux-checks.conf thinlinux-heartbeat.env; do
  if [[ ! -f /etc/$f ]]; then
    sudo install -m 600 "$REPO/host/$f.example" "/etc/$f"
    echo "!! Edit /etc/$f and put in the real value."
  fi
done

if [[ -n $BACKUP ]]; then
  echo "== Restoring data from $BACKUP"
  tar -xzf "$BACKUP" -C "$HOME_DIR"
fi

echo "== Services"
for s in "${SERVICES[@]}"; do
  install -d "$HOME_DIR/$s"
  cp -r "$REPO/services/$s/." "$HOME_DIR/$s/"
  if [[ -f $HOME_DIR/$s/.env.example && ! -f $HOME_DIR/$s/.env ]]; then
    echo "!! $s needs ~/$s/.env (see .env.example). Skipping it for now."
    continue
  fi
  # A service with prepare.sh fetches what it needs first (movie-suggester
  # clones its private code repo). If that fails, skip it and say why.
  if [[ -x $HOME_DIR/$s/prepare.sh ]] && ! "$HOME_DIR/$s/prepare.sh"; then
    echo "!! $s: prepare.sh failed. See services/$s/README.md. Skipping it for now."
    continue
  fi
  (cd "$HOME_DIR/$s" && sudo docker compose up -d)
done

echo "== Timers"
sudo systemctl enable --now thinlinux-backup.timer thinlinux-checks.timer thinlinux-heartbeat.timer

cat <<'MSG'

Done. Still to do by hand:
  - sudo tailscale up       (log in to your tailnet)
  - fill in any /etc file flagged with !! above
  - log out and back in so the docker group applies
MSG
