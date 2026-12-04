# Zigbee2MQTT + Mosquitto on ThinLinux (Sonoff Dongle Plus MG24)

Run these when the dongle arrives. Every command has a comment saying what it does.

The files below are also in this repo. On ThinLinux you can copy them instead of pasting:
```
git clone https://github.com/tmaio1/Homelab.git ~/Homelab   # or: git -C ~/Homelab pull
cp -r ~/Homelab/services/mosquitto ~/Homelab/services/zigbee2mqtt ~/   # each service lives in ~/<name>
```
Then skip the `nano` lines for files that are already there.

## 0. Plug it in the right way
- Use the USB extension cable from the box, so the dongle sits a foot or more from the thin client. Metal cases and USB 3 ports put out 2.4 GHz noise that drowns Zigbee.
- Plug the cable into a black USB 2 port, not a blue USB 3 one.
- Keep the antenna upright and away from SSDs and USB 3 drives.

## 1. Find the dongle
```
sudo pacman -S --needed usbutils   # lsusb comes in this package
lsusb                              # lists USB devices; look for a Sonoff, Silicon Labs or WCH line
ls -l /dev/serial/by-id/           # stable name that survives reboots; copy the SONOFF line
sudo dmesg | tail -n 20            # kernel log: shows the driver and ttyUSB0 or ttyACM0
ss -ltn | grep -E ':(1883|8080)\b'  # prints nothing if MQTT 1883 and frontend 8080 are free
```
Expect a path like `/dev/serial/by-id/usb-SONOFF_SONOFF_Dongle_Plus_MG24_<serial>-if00-port0`.

## 2. Mosquitto (the MQTT broker)
```
mkdir -p ~/mosquitto/{auth,data}   # folder for the service, its password file and data
cd ~/mosquitto
nano compose.yaml                  # paste the compose file below
nano mosquitto.conf                # paste the config below
```
compose.yaml:
```yaml
# Mosquitto MQTT broker on ThinLinux: lives in ~/mosquitto
# Host network like the other services. Port 1883 is not in the firewalld
# public zone, so only this box and Tailscale can reach it.
services:
  mosquitto:
    image: eclipse-mosquitto:2
    container_name: mosquitto
    restart: unless-stopped
    network_mode: host
    deploy:
      resources:
        limits:
          memory: 64M                 # a tiny broker; uses a few MB
    volumes:
      - ./mosquitto.conf:/mosquitto/config/mosquitto.conf:ro
      - ./auth:/mosquitto/auth        # password file (never in git)
      - ./data:/mosquitto/data        # retained messages
```
mosquitto.conf:
```
# Mosquitto config for ThinLinux.
# Mosquitto only allows comments on their own lines, not after a setting.

# Plain MQTT on 1883. firewalld keeps it off the LAN; Tailscale can reach it.
listener 1883

# Every client must log in with a user from the password file.
allow_anonymous false
password_file /mosquitto/auth/passwd

# Keep retained messages (like device states) across restarts.
persistence true
persistence_location /mosquitto/data/

# Send logs to `docker logs mosquitto`.
log_dest stdout
```
Make two logins, one for Zigbee2MQTT and one for Home Assistant:
```
docker run --rm -it -v "$PWD/auth:/mosquitto/auth" eclipse-mosquitto:2 \
  mosquitto_passwd -c /mosquitto/auth/passwd z2m            # -c creates the file; asks for a password twice
docker run --rm -it -v "$PWD/auth:/mosquitto/auth" eclipse-mosquitto:2 \
  mosquitto_passwd /mosquitto/auth/passwd homeassistant     # no -c, so it adds instead of overwriting
sudo chown -R 1883:1883 auth data   # 1883 is the mosquitto user inside the image
sudo chmod 600 auth/passwd          # only that user can read the hashes
docker compose up -d                # start it in the background
docker logs mosquitto               # expect "Opening ipv4 listen socket on port 1883" and no errors
```
Store both passwords in Bitwarden.

## 3. Zigbee2MQTT
```
mkdir -p ~/zigbee2mqtt/data && cd ~/zigbee2mqtt
nano compose.yaml                   # paste the compose file below
echo 'ZIGBEE_ADAPTER=/dev/serial/by-id/PASTE-YOURS' > .env   # the path from step 1
nano data/configuration.yaml        # paste the template below; put the z2m password in place of CHANGE_ME
chmod 600 .env data/configuration.yaml   # it will soon hold the network key
docker compose up -d
docker logs -f zigbee2mqtt          # watch it start; Ctrl+C stops watching, not the container
docker stats --no-stream mosquitto zigbee2mqtt   # memory use vs the caps
```
compose.yaml:
```yaml
# Zigbee2MQTT on ThinLinux: lives in ~/zigbee2mqtt
# Host network like the other services. The frontend on 8080 is not in the
# firewalld public zone, so it is reachable over Tailscale only.
services:
  zigbee2mqtt:
    image: ghcr.io/koenkk/zigbee2mqtt:2
    container_name: zigbee2mqtt
    restart: unless-stopped
    network_mode: host
    deploy:
      resources:
        limits:
          memory: 384M
    devices:
      # The dongle's stable path, set in .env; inside the container it is /dev/zigbee
      - ${ZIGBEE_ADAPTER:?set ZIGBEE_ADAPTER in .env}:/dev/zigbee
    volumes:
      - ./data:/app/data              # configuration.yaml, database, network backup
      - /run/udev:/run/udev:ro        # lets Zigbee2MQTT read the adapter's USB info
    environment:
      TZ: America/New_York
      Z2M_ONBOARD_NO_SERVER: "1"      # never open the unauthenticated setup page
```
data/configuration.yaml:
```yaml
# Zigbee2MQTT config template. Copy to data/configuration.yaml,
# then put the z2m MQTT password in place of CHANGE_ME.
# data/ is git-ignored: once started it also holds the network key.
version: 5

homeassistant:
  enabled: true              # announce devices to Home Assistant over MQTT

mqtt:
  base_topic: zigbee2mqtt
  server: mqtt://127.0.0.1:1883
  user: z2m
  password: CHANGE_ME

serial:
  port: /dev/zigbee          # mapped from the by-id path in compose.yaml
  adapter: ember             # Silicon Labs EmberZNet firmware
  baudrate: 115200           # Sonoff's official firmware speed
  rtscts: false              # the MG24 only does software flow control

advanced:
  channel: 25                # away from Wi-Fi channels 1 and 6; set before pairing
  network_key: GENERATE      # random key written back on first start
  pan_id: GENERATE
  ext_pan_id: GENERATE
  log_level: info

frontend:
  enabled: true
  port: 8080
```
Channel 25 sits above Wi-Fi channels 1 and 6. If your router uses Wi-Fi channel 11, 15 may be cleaner. Pick before pairing anything, because changing it later means re-pairing.

Good start: the log says it connected to the MQTT server and the coordinator started. Then open http://thinlinux:8080 from a Tailscale device. Settings > About should show Coordinator EmberZNet with a revision.

## 4. Only if it won't start: check the firmware
The MG24 is reported to ship with Zigbee coordinator firmware (7.4.x, which Zigbee2MQTT supports). If the log shows `HOST_FATAL_ERROR`, a timeout, or About says router:
1. `docker compose down`, unplug the dongle, plug it into the laptop.
2. On the laptop, give your user serial access: `sudo usermod -aG uucp $USER`, then log out and in.
3. Open the SONOFF Dongle Flasher in Chrome or Chromium (Web Serial), Connect, choose the Zigbee coordinator (NCP) firmware, not router, Thread or MultiPAN, and Flash.
4. Keep `baudrate: 115200` for Sonoff's official firmware. Community builds run at 460800 and need that set instead.

## 5. Connect Home Assistant
Settings > Devices & services > Add integration > MQTT. Broker `127.0.0.1`, port `1883`, user `homeassistant` and its password. A Zigbee2MQTT Bridge device appears; every paired device shows up on its own.

## 6. Pair something
In the Zigbee2MQTT page press Permit join (All), then put the device in pairing mode. Join closes by itself after a few minutes.

## 7. Follow-ups
**Backup.** `sudo nano /usr/local/bin/thinlinux-backup` and:
- add `zigbee2mqtt` to the `docker stop` line and to the `docker start` line in the trap,
- add `mosquitto/mosquitto.conf mosquitto/auth mosquitto/data zigbee2mqtt` to the end of the `tar` line.
Then test:
```
sudo systemctl start thinlinux-backup.service    # run tonight's backup now
tar -tzf "$(ls -t ~/backups/thinlinux-*.tar.gz | head -1)" | grep -E 'mosquitto|zigbee2mqtt' | head   # lists the new files
```
`zigbee2mqtt/data/coordinator_backup.json` and the network key in `configuration.yaml` let a new dongle take over without re-pairing.

**Uptime Kuma** (http://thinlinux:3001):
- TCP Port monitor, "Mosquitto", host 127.0.0.1, port 1883, retries 2, ntfy on.
- HTTP monitor, "Zigbee2MQTT", http://127.0.0.1:8080, retries 2, ntfy on. Zigbee2MQTT stops if it loses the dongle, so this catches that too.

**Repo.** Once both run, add `mosquitto zigbee2mqtt` to `SERVICES` in setup.sh, copy the backup script change into host/bin/thinlinux-backup, and list both in the README.
