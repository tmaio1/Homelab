# Movie suggester on ThinLinux

The movie picker page, always on, at port 8766:

- At home: `http://192.168.1.207:8766/?t=<key>`
- Anywhere with Tailscale on: `http://thinlinux:8766/?t=<key>`

The `?t=` key is the page's password; `cat ~/movie-suggester/data/.ui_url` prints the full link.

It runs in a small `python:3.13-alpine` container. The code comes from the private repo `tmaio1/movie-suggester`, so this folder only holds how it runs.

## What lives where on ThinLinux

```
~/movie-suggester/
  compose.yaml, prepare.sh, README.md   copied from this folder
  app/                                  clone of the private code repo (read-only to the container)
  data/                                 HOME inside the container
    .config/movies/config.json          TMDB key, TMDB login, Letterboxd username (private)
    .local/share/movies/library.json    ratings, seen, watchlist, skips
    .ui_token, .ui_url                  the page's key and link
    .cache/movies/                      TMDB answers, refills itself (not backed up)
```

## First-time setup

### 0. Quick checks (on ThinLinux)
```
ssh trevor@thinlinux
id -u
groups
ls ~/movie-suggester
```
- `id -u`: should print `1000`. The container runs as user 1000 so the files it writes stay yours. If it prints something else, change the `user:` line in `compose.yaml` to match (`id -g` gives the second number).
- `groups`: should include `docker`. If not, put `sudo` in front of every `docker` command below.
- `ls ~/movie-suggester`: should say "No such file or directory". If it lists files, stop and ask first, so nothing gets mixed up.

### 1. Let ThinLinux read the private repo (deploy key)
```
ssh-keygen -t ed25519 -f ~/.ssh/movies_deploy -N "" -C "thinlinux movie-suggester"
cat ~/.ssh/movies_deploy.pub
```
- `ssh-keygen ...`: makes a key just for this repo. `-f` names the file, `-N ""` means no passphrase so the box can pull without you, `-C` is a label.
- `cat ...pub`: prints the public half, which is safe to paste.

On GitHub: **movie-suggester > Settings > Deploy keys > Add deploy key**. Title `ThinLinux`, paste the key, leave **Allow write access** off. That key can read this one repo and nothing else.

```
cat >> ~/.ssh/config <<'CFG'
Host github-movies
    HostName github.com
    User git
    IdentityFile ~/.ssh/movies_deploy
    IdentitiesOnly yes
CFG
chmod 600 ~/.ssh/config
```
- The `Host github-movies` block is a nickname: anything sent to `github-movies` goes to github.com with the deploy key. `IdentitiesOnly yes` stops ssh offering your other keys.
- `chmod 600`: ssh refuses a config file that others can write.

### 2. Put the service folder in place
```
[ -d ~/Homelab ] && git -C ~/Homelab pull || git clone https://github.com/tmaio1/Homelab.git ~/Homelab
mkdir -p ~/movie-suggester
cp -r ~/Homelab/services/movie-suggester/. ~/movie-suggester/
~/movie-suggester/prepare.sh
```
- Line 1: updates your copy of this repo if it's already at `~/Homelab`, otherwise clones it there.
- `mkdir -p`: makes the service folder (no error if it exists).
- `cp -r .../. ~/movie-suggester/`: copies this folder's files in; the `/.` copies the contents, not the folder itself.
- `prepare.sh`: makes `data/` (private, owned by you) and clones the code into `app/`. The first time, ssh asks whether to trust github.com: check the fingerprint against GitHub's "GitHub's SSH key fingerprints" docs page, then type `yes`.

### 3. Bring your ratings and TMDB key over from the phone
On the phone, in Termux:
```
mstop
termux-setup-storage
mkdir -p ~/storage/downloads/movies-move
cp ~/.local/share/movies/library.json ~/.config/movies/config.json ~/storage/downloads/movies-move/
```
- `mstop`: stops the phone's page so nothing changes mid-copy.
- `termux-setup-storage`: lets Termux see the phone's Downloads (tap Allow; skip if done before).
- `mkdir` + `cp`: puts copies of your library and config in Downloads, where the Files app can see them.

In the Files app: **Downloads > movies-move**, select both files > **Share > Tailscale > ThinLinux**.

On ThinLinux:
```
cd ~/movie-suggester/data
sudo tailscale file get .
sudo chown trevor:trevor library.json config.json
mkdir -p .config/movies .local/share/movies
mv config.json .config/movies/ && chmod 600 .config/movies/config.json
mv library.json .local/share/movies/
```
- `tailscale file get .`: collects the files you just sent into this folder. It runs as root, so `chown` hands them back to you.
- `mkdir -p`: the folders the app expects inside its HOME.
- `mv` + `chmod 600`: config goes in place, readable only by you, since it holds your TMDB key.
- `mv library.json`: your ratings go in place.

Back in Termux, remove the copies (one of them holds your TMDB key):
```
rm -r ~/storage/downloads/movies-move
```

### 4. Start it
```
cd ~/movie-suggester
docker compose up -d
docker compose ps
curl -s localhost:8766/health; echo
cat data/.ui_url; echo
```
- `up -d`: downloads the Python image the first time, then starts the page in the background. `restart: unless-stopped` brings it back after reboots.
- `ps`: look for `Up`; after about a minute it also says `(healthy)`.
- `curl ...`: should print `ok`.
- `cat data/.ui_url`: your link, `http://thinlinux:8766/?t=...`.

### 5. The `movies` command on ThinLinux
```
echo "alias movies='docker exec -it movie-suggester python /app/movies.py'" >> ~/.bashrc && source ~/.bashrc
movies list
```
- The alias runs the same command-line tool inside the container, so `movies rate ...`, `movies letterboxd ...` and the rest work like on the phone.
- `movies list`: should show the same library as the phone.

### 6. Let devices on your home network open it
```
sudo firewall-cmd --permanent --zone=public --add-rich-rule='rule family="ipv4" source address="192.168.1.0/24" port port="8766" protocol="tcp" accept'
sudo firewall-cmd --reload
sudo firewall-cmd --zone=public --list-rich-rules
```
- The rich rule opens 8766 only to your home network (192.168.1.x), not the internet. It's the same rule as in `host/firewalld/public.xml`.
- `--permanent` saves it, `--reload` applies it, `--list-rich-rules` shows it.
- Tailscale is already trusted, so away from home just works with Tailscale on.

### 7. Add it to the nightly backup
```
diff /usr/local/bin/thinlinux-backup ~/Homelab/host/bin/thinlinux-backup
sudo install -m 755 ~/Homelab/host/bin/thinlinux-backup /usr/local/bin/
sudo systemctl start thinlinux-backup && journalctl -u thinlinux-backup -n 3 --no-pager
tar -tzf "$(ls -t ~/backups/thinlinux-*.tar.gz | head -1)" | grep movie-suggester | head
```
- `diff`: shows what changes. It should only be the comment and the `tar` lines adding `movie-suggester/data`. If it shows anything else, stop: the box has changes the repo doesn't, and installing would undo them.
- `install -m 755`: copies the new script in place, executable.
- `systemctl start ...`: a test run now. It pauses Home Assistant for about 15 seconds, like every night.
- `tar -tzf ... | grep`: lists your movie files inside the newest backup.

### 8. Watch it in Uptime Kuma
Open `http://thinlinux:3001` > **Add New Monitor**:
- Monitor Type: **HTTP(s)**
- Friendly Name: `Movie suggester`
- URL: `http://127.0.0.1:8766/health`
- Retries: `2`, and turn on your ntfy notification.

Uptime Kuma runs on the host network too, so `127.0.0.1` reaches the page. `/health` needs no key and shows nothing private.

### 9. Open it on your devices
- **Pixel:** open the `thinlinux` link with Tailscale on (works anywhere), or the `192.168.1.207` one at home. In Chrome, **⋮ > Add to home screen** for a one-tap icon.
- **TV room PC:** `http://192.168.1.207:8766/?t=<key>`, then bookmark it.

Same key on every device. Treat the link like a password.

### 10. Retire the phone copy
Once the new page shows your ratings, in Termux:
```
mv ~/.local/share/movies/library.json ~/.local/share/movies/library.json.old
sed -i '/movie-suggester\/shortcuts.sh/d' ~/.bashrc
```
- `mv`: keeps the old library as a spare but makes the phone tool start empty, so you can't rate there by mistake and have the two drift apart.
- `sed -i '/.../d'`: deletes the line that loads `mui` and `mstop` from `.bashrc`. Takes effect in a new Termux session.

## Updating
```
~/movie-suggester/prepare.sh && docker restart movie-suggester
```
- `prepare.sh` runs `git pull` in `app/`; the restart loads the new code. No image to rebuild.

If this folder's `compose.yaml` changed in the repo:
```
git -C ~/Homelab pull && cp ~/Homelab/services/movie-suggester/compose.yaml ~/movie-suggester/ && cd ~/movie-suggester && docker compose up -d
```

## Rebuilding the box
`setup.sh` copies this folder, restores `data/` from the backup and runs `prepare.sh`. The deploy key isn't backed up, so on a fresh box do step 1 first (a new key; delete the old one on GitHub). If you forget, setup skips this service with a note; do step 1, then:
```
~/movie-suggester/prepare.sh && cd ~/movie-suggester && docker compose up -d
```
Then step 6 is already covered by `public.xml`, and steps 7 and 8 by the restored script and Uptime Kuma's data.

## When something's off
- `docker logs movie-suggester --tail 20`: the page's log.
- Page says "Open the full link with the key at the end": the link is missing its `?t=` key. `cat ~/movie-suggester/data/.ui_url`.
- `movies` says permission denied on the Docker socket: your user isn't in the `docker` group yet; use `sudo` or log out and back in.
