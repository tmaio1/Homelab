# Homelab

Config for ThinLinux, a Dell Wyse 5070 running Arch Linux that hosts my home services in Docker. Everything here is config; data comes from the nightly backups, and secrets never go in git.

## Layout

```
setup.sh                 rebuilds the box
services/<name>/         one folder per service, copied to ~/<name> on ThinLinux
  homeassistant/         Home Assistant (port 8123)
  adguard/               AdGuard Home (DNS 53, UI 80)
  uptime-kuma/           Uptime Kuma (3001, Tailscale only)
  movie-suggester/       movie picker page (8766, home network and Tailscale)
host/
  bin/                   thinlinux-backup, thinlinux-checks
  systemd/               backup, checks and heartbeat services and timers
  firewalld/             public and trusted zones
  packages.txt           packages installed on top of base
  *.example              stand-ins for the secret files in /etc
thinlinux-hardening/     notes from the first hardening pass
```

## Rebuilding

1. Install Arch, create the user `trevor`, and set up SSH.
2. Copy the newest backup archive from the laptop (`~/backups/thinlinux/`).
3. Clone this repo and run:

```
git clone https://github.com/tmaio1/Homelab.git
cd Homelab
./setup.sh ~/thinlinux-YYYY-MM-DD_HHMM.tar.gz
```

4. Do the steps it prints at the end: `tailscale up`, and the real values for any secret file.

## Adding a service

1. Make `services/<name>/compose.yaml`. Use `network_mode: host` like the others.
2. If it needs secrets, put them in `.env` and commit only `.env.example`.
   If it needs something fetched first (like code from a private repo), add an executable `prepare.sh`; `setup.sh` runs it before starting the service.
3. Add `<name>` to `SERVICES` in `setup.sh`.
4. Add its data folder to `host/bin/thinlinux-backup` so it gets backed up.
5. Commit and push.

## Secrets

These live only on ThinLinux and are git-ignored:

- `/etc/thinlinux-checks.conf`: the Home Assistant webhook ID for alerts
- `/etc/thinlinux-heartbeat.env`: the healthchecks.io ping URL
- `~/.ssh/movies_deploy`: the read-only deploy key for the private movie-suggester repo (make a new one on a rebuild)
- any service's `.env`
- service data (`config/`, `conf/`, `data/` and similar), which holds tokens and password hashes

## Not covered yet

- SSH key-only settings and the Tailscale login are still done by hand.
- The laptop's 9 AM backup pull units.
