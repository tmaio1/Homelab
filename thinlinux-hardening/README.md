# ThinLinux hardening: firewall, backups and health checks

ThinLinux is a Dell Wyse 5070 thin client running Arch Linux. It hosts Home Assistant and AdGuard Home in Docker (both on the host network) and is reachable over the LAN and Tailscale. These notes cover the first hardening pass, done November 2026.

## What it does

| Piece | How | When |
|---|---|---|
| Firewall | firewalld, public zone allows only what's needed, Tailscale trusted | Always, from boot |
| Backups | Script archives HA and AdGuard config, keeps 14 | Nightly 3:30 AM (systemd timer) |
| Off-box copy | Laptop pulls the archives over Tailscale with rsync, keeps 60 days | Daily 9 AM (laptop user timer) |
| Health checks | Failed SSH logins, pending updates, disk use, failed services | Daily 8 AM; summary at every login, phone push only on problems |

## 1. Firewall (firewalld)

firewalld was picked over raw nftables because it's the tool RHEL/Rocky use (RHCSA). It runs on the nftables backend and only manages its own table, so Docker's rules live alongside it. Docker registers its own `docker` zone when the daemon restarts.

Rules were loaded with `firewall-offline-cmd` before the first start, so SSH never dropped:

```
public  (enp4s0):  services dhcpv6-client dns http mdns ssdp ssh
                   ports    8123/tcp 41641/udp
trusted (tailscale0)
docker  (docker0, created by Docker)
```

- `dns` and `http`: AdGuard Home (DNS on 53, web UI on 80)
- `8123/tcp`: Home Assistant
- `mdns`, `ssdp`: `thinlinux.local` and device discovery for HA
- `41641/udp`: Tailscale direct connections
- Not opened yet: go2rtc 18555 (for CCTV later)

Tested from the laptop in a second terminal before closing the first: SSH over LAN and Tailscale, HA returns 200, AdGuard UI 302, and AdGuard blocks a test domain.

```
sudo firewall-cmd --get-active-zones
sudo firewall-cmd --zone=public --list-all
```

## 2. Nightly backup

The box clock was UTC, so the time zone was fixed first: `sudo timedatectl set-timezone America/New_York`.

`/usr/local/bin/thinlinux-backup`:

```bash
#!/usr/bin/env bash
set -euo pipefail
SRC=/home/trevor
DEST=/home/trevor/backups
KEEP=14
ARCHIVE="$DEST/thinlinux-$(date +%F_%H%M).tar.gz"
install -d -m 700 -o trevor -g trevor "$DEST"
docker stop homeassistant                 # consistent SQLite database
trap 'docker start homeassistant' EXIT    # always restart, even on error
tar -czf "$ARCHIVE" -C "$SRC" homeassistant adguard/compose.yaml adguard/conf
chown trevor:trevor "$ARCHIVE"
chmod 600 "$ARCHIVE"                      # archives hold secrets
ls -1t "$DEST"/thinlinux-*.tar.gz | tail -n +$((KEEP + 1)) | xargs -r rm --
echo "Backup written: $ARCHIVE ($(du -h "$ARCHIVE" | cut -f1))"
```

`/etc/systemd/system/thinlinux-backup.service` (Type=oneshot, Requires/After docker.service) and `thinlinux-backup.timer`:

```ini
[Timer]
OnCalendar=*-*-* 03:30
Persistent=true      # runs at next boot if a night was missed
```

## 3. Copy to the laptop

The laptop pulls (rather than the server pushing), so the server holds no credentials for the laptop. User units in `~/.config/systemd/user/`:

```ini
# pull-thinlinux-backups.service
[Service]
Type=oneshot
ExecStart=/usr/bin/rsync -a trevor@thinlinux:backups/ %h/backups/thinlinux/
ExecStartPost=/usr/bin/find %h/backups/thinlinux -name 'thinlinux-*.tar.gz' -mtime +60 -delete
```

No `--delete` on rsync on purpose: if the server's backup folder were ever emptied, the laptop copy survives. The timer runs at 09:00 with `Persistent=true`, enabled with `systemctl --user enable --now`.

## 4. Health checks

`/usr/local/bin/thinlinux-checks` runs daily from `thinlinux-checks.timer` (08:00, Persistent, after network-online and docker). It:

- counts sshd login failures in the last 24h (alert above 5; SSH is only reachable from the LAN and tailnet)
- counts pending updates with `checkupdates` from pacman-contrib (alert at 50+)
- checks root disk use (alert at 80%)
- lists failed systemd units (alert on any)

It always writes a summary to `/etc/motd.d/50-thinlinux-checks`, which PAM prints at every SSH login:

```
ThinLinux checks Mon Nov 30 1:58 PM:
  SSH failures 24h: 0 | updates: 4 | disk: 7% | failed units: none
  All clear.
```

When something is over a limit, it POSTs a message to a Home Assistant webhook, and an automation sends it to the HA phone app:

```yaml
triggers:
  - trigger: webhook
    webhook_id: <random ID, see below>
    allowed_methods: [POST]
    local_only: true
actions:
  - action: notify.mobile_app_<phone>
    data:
      title: ThinLinux needs a look
      message: "{{ trigger.data.message }}"
```

The webhook ID lives in `/etc/thinlinux-checks.conf` (root, mode 600) so it stays out of the script, shell history and this repo.

## Lessons

- Pre-load firewall rules offline, then test from a second session before closing the first.
- Set the time zone before writing timers, or `03:30` means UTC.
- `checkupdates` needs `fakeroot`.
- In a phone terminal, multi-line pastes can lose lines; `sudo -v` first and joining commands with `&&` helps.

## Useful commands

```
systemctl list-timers 'thinlinux-*'
journalctl -u thinlinux-backup -u thinlinux-checks -n 20 --no-pager
systemctl --user list-timers          # on the laptop
```
