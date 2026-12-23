# host

The tower's own NixOS (otium ADR §13): sshd on 8922 by key only, Hoppy's wg0 (its public IPv4 and default
route), Tailscale onto the house, docker, kvm and the GitLab runners, plus a root password for the BMC console. `flake.nix` also builds the kexec
installer that reinstalls the tower, and nixvm, the NixOS build box that runs on the tower until the wipe.

## Check

CI has no Nix runner yet, so the VM tests run on nixvm:

```sh
nix flake check ./host   # tests/wg0.nix and tests/tower.nix
```

`tests/tower.nix` runs `tower.nix` without `tower-hardware.nix`, so no disks and no boot loader.

## Wipe and reinstall

Kexec into an installer that keeps wg0 up, so SSH survives. Then disko, the restore tree, nixos-install.
Rehearsed end to end on a copy of the tower's Debian with its exact disk layout: SSH back from the installer in
32–72 s, nixos-install 12–21 min, SSH back after the reboot in 28–43 s.

```plantuml
@startuml
start
:gates pass;
:kexec into the installer;
if (installer answers on 8922 within 15 min?) then (yes)
else (no)
  :BMC console; power cycle if hung;
  :Debian boots, disks untouched;
  stop
endif
:disko erases both NVMe drives;
:restore tree onto /mnt;
:nixos-install;
:new SSH host key, fingerprint read over the installer's SSH;
:reboot;
if (admin answers on 8922?) then (yes)
else (no)
  :ISO over BMC virtual media;
  :mount, fix, nixos-install again;
endif
:checks, in order;
stop
@enduml
```

### Gates

Nothing starts until every one holds.

1. `nix flake check ./host` is green on nixvm. A table lists every repo of the four runners in `cfg.nix` with
   its commit and its full pipeline run on nixvm's runner toolset, plus `git push --mirror --dry-run` to GitHub
   with the runner's key. A red one blocks the wipe unless it's red today too. Jobs that publish, deploy, tag,
   release or push are skipped there and listed, to check right after the install.
2. fdroid.otium.run serves from CloudFront, not the tower.
3. The 12-20 backup opens: `host/restore.sh` unpacks it into a fresh dir. A fresh `host/backup.sh` on the day
   captures anything newer on the keep list.
4. The kexec tarball (`nix build ./host#kexec` on nixvm) is in the laptop's platform checkout, and both backup
   archives are on the laptop. nixvm dies with the wipe.
5. BMC: logged in, and an ISO mounts over virtual media through the path we'd use with the tower down, not
   through the tower. The recovery ISO is ready (see Open).
6. This runbook ran literally against the rehearsal VM, start to finish.
7. Rob is on standby for the window. The owner can approve a Tailscale login. `TOWER_ROOT_PASSWORD` is in
   `~/.secrets.env`.
8. The owner knows what disko erases for good, with nothing saved: the juno.casa services and all the media,
   including Matrix history, Paperless documents, wger data, Home Assistant and the Plaid sync. They get rebuilt
   later.

The owner says go before step 1 (kexec) and again before step 3 (disko): both are one-way.

### Steps

Run from the laptop, in the platform checkout. `T` is the tower over Hoppy's wg0: the same address throughout.

```sh
T() { ssh -o BatchMode=yes -i ~/sb-mac.pem -p 8922 "$@"; }   # a function, so zsh runs it too
B=~/tower-backup                         # backup.sh's dest dir
# no new job from here on: rom's nightly (08:00 UTC, builds for hours) and today's six runners paused in GitLab;
# fsenergy and agent-framework, then cfg.nix's four. Each prints "paused":true
glab api -X PUT projects/otium-hq%2From/pipeline_schedules/4637181 -f active=false | grep -o '"active":[a-z]*'
for r in 46119506 49360397 52215890 52646270 54774255 55886176; do
  glab api -X PUT runners/$r -f paused=true | grep -o '"paused":[a-z]*'; done
T admin@173.211.12.43 '! pgrep -P "$(pgrep -o -x gitlab-runner)"'   # no job running: each is gitlab-runner's child
host/backup.sh "$B"                      # on the day; writes tower-<ts> and work-<ts> plus .sha256
A=$(ls -t "$B"/tower-*.tar.gz | head -1)  # the tower archive it just wrote
host/restore.sh "$A" ~/tower-tree   # also hashes TOWER_ROOT_PASSWORD into etc/root-password.hash
```

1. Kexec. The installer gets admin's authorized key as root's, Debian's SSH host keys and wg0's key, so the same
   `known_hosts` entry still matches.
   ```sh
   T admin@173.211.12.43 'sudo tar -C /root -xzf - && sudo /root/kexec/run' < nixos-kexec-installer-x86_64-linux.tar.gz
   until T -o ConnectTimeout=5 root@173.211.12.43 'grep -q Zokor /etc/os-release'; do sleep 10; done
   ```
   Never stop wg-quick-wg0 in the installer. It carries SSH and the default route.
2. Copy host/ in: `tar -cf - host | T root@173.211.12.43 'tar -C /root -xf -'`
3. Disko. This erases both NVMe drives.
   ```sh
   T root@173.211.12.43 '"$(nix build --no-link --print-out-paths /root/host#nixosConfigurations.tower.config.system.build.diskoScript)"'
   T root@173.211.12.43 'lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINTS; findmnt /mnt/boot'   # vfat on /mnt/boot
   ```
4. Restore tree: `tar -C ~/tower-tree -cf - . | T root@173.211.12.43 'tar -C /mnt --no-same-owner --no-overwrite-dir -xf -'`
5. Install. It's done when the log ends with `installation finished!`.
   ```sh
   T root@173.211.12.43 'nohup nixos-install --flake /root/host#tower --no-root-passwd > /root/install.log 2>&1 &'
   while T root@173.211.12.43 'pgrep -f "[n]ixos-install" >/dev/null'; do sleep 60; done   # [n]: never matches this check's own shell
   T root@173.211.12.43 'tail -1 /root/install.log'
   ```
6. New host key, made here so its fingerprint arrives over an SSH session we already trust:
   ```sh
   T root@173.211.12.43 'ssh-keygen -q -t ed25519 -N "" -f /mnt/etc/ssh/ssh_host_ed25519_key && ssh-keygen -lf /mnt/etc/ssh/ssh_host_ed25519_key.pub'
   ```
7. Reboot: `T root@173.211.12.43 reboot`. Then `ssh-keygen -R '[173.211.12.43]:8922'`, and on the first login
   as admin accept only the fingerprint from step 6.

### Checks, in order

1. SSH as admin and as gitlab-runner lands in zsh with its emoji prompt. The BMC console takes root with
   `TOWER_ROOT_PASSWORD`.
2. wg0: `sudo wg show wg0 latest-handshakes` is recent.
3. docker is active: `docker run --rm hello-world`.
4. The mirror key: as gitlab-runner, `ssh -T git@github.com` greets it by name.
5. Restored files: `/etc/environment` (root, 0600) without PATH, JAVA_HOME, ANDROID_HOME or ANDROID_SDK_ROOT;
   `/srv/fdroid` whole; `/opt/arcnode/arcnode-ems-release.keystore` and `~gitlab-runner/.ssh` the runner's;
   `/srv/rom/keys` the runner's with `keys.mk`, dir 0700, the 90 `*.pk8` 0600 and the rest 0644.
6. Runners, each reusing its glrt- token from the backup (GitLab's check of the tokens is unrehearsed). Until
   every name in `cfg.nix` has its file, the runner shows as failed; write them together, then restart it:
   ```sh
   for n in engineering-with-ai otium otium-hq arcnode; do
     tar -xzOf "$A" etc/gitlab-runner/config.toml \
       | awk -v n="$n" '$1=="name"{m=($3=="\""n"\"")} m && $1=="token"{gsub(/"/,"",$3); print "CI_SERVER_URL=https://gitlab.com"; print "CI_SERVER_TOKEN=" $3}' \
       | T admin@173.211.12.43 "sudo install -D -m 600 /dev/stdin /etc/gitlab-runner/$n.env"
   done
   T admin@173.211.12.43 'sudo grep -c "^CI_SERVER_TOKEN=glrt-" /etc/gitlab-runner/*.env; sudo systemctl restart gitlab-runner'
   ```
   Each file counts 1. The tokens keep their runner IDs, still paused: unpause cfg.nix's four
   (`for r in 52215890 52646270 54774255 55886176; do glab api -X PUT runners/$r -f paused=false; done`).
   Then the first pipelines, below.
7. Tailscale: `sudo tailscale up --accept-routes`; the owner approves the login.
8. F-Droid: `sudo systemctl start fdroid-publish` runs the restored publish.sh (an idempotent sync to S3);
   `systemctl show -p Result fdroid-publish` says `Result=success`. Then, from the laptop, `delivery/check.py`
   passes: it checks the signature and every APK hash as a phone would.

### First pipelines, in order

1. As gitlab-runner (`ssh -p 8922 gitlab-runner@173.211.12.43`), what today's runner was given by hand, each
   followed by its check:
   ```sh
   # today's default toolchain first: on a fresh rustup, the first toolchain installed becomes the default
   rustup default 1.98.1
   rustup default | grep -q '^1.98.1'
   # nightly's rust-src, for the ESP32 repos' std builds
   rustup toolchain install nightly --component rust-src
   rustup component list --installed --toolchain nightly | grep -x rust-src
   # the AVD the React Native repos' Detox tests boot, as today's: pixel_6, 1536M, 6 GB data, no GPU
   echo no | $ANDROID_HOME/cmdline-tools/*/bin/avdmanager create avd -n Pixel_6_API_33 -d pixel_6 \
     -k 'system-images;android-33;google_apis_playstore;x86_64'
   sed -i -E 's/^hw.ramSize=.*/hw.ramSize=1536M/; s/^disk.dataPartition.size=.*/disk.dataPartition.size=6442450944/;
     s/^hw.gpu.enabled=.*/hw.gpu.enabled=no/' ~/.android/avd/Pixel_6_API_33.avd/config.ini
   $ANDROID_HOME/emulator/emulator -list-avds | grep -x Pixel_6_API_33
   ```
2. engineering-with-ai and otium. Siblings first, since some repos read another's checkout in the runner's builds
   dir: python-mcp-server before python-pydantic-ai in each group that has both (`uv run --project
   ../python-mcp-server`), and dlr-rtu-firmware before dlr-rtu-pcb (its notebook imports `../dlr-rtu-firmware`).
3. The owner-approved lines that only work here: no `export JAVA_HOME=` in java-spring-jpa, ems-der-control-api
   and mock-derms-dispatch-api; `playwright install chromium`, without `--with-deps`, in typescript-react-web,
   ems-hmi and platform-api. Each pipeline green.
4. Boards. ESP32-C3: `lsusb` lists `303a:1001`, and as gitlab-runner `probe-rs list` finds it; then the check
   jobs of rust-embassy and dlr-line-loading-sim. Pi: the healthcheck and hardware-in-loop steps of
   dlr-rtu-firmware and python-circuitpython. nixvm has neither board.
5. arcnode, then gate 1's skipped jobs and rom's kernel, node, boot-test and release jobs. Then rom's nightly back
   on: `glab api -X PUT projects/otium-hq%2From/pipeline_schedules/4637181 -f active=true`.

### Job passwords

Every job sees `/etc/environment`, as on Debian. To add one: `sudoedit /etc/environment`, then
`sudo systemctl restart gitlab-runner` while no job runs (a restart kills running jobs). Leave out PATH and the
names in toolset.nix's `env` (JAVA_HOME, ANDROID_HOME, ANDROID_SDK_ROOT, PKG_CONFIG_PATH, KICAD9_SYMBOL_DIR):
they'd override the toolset's.

### If it goes wrong

| Where | Do |
|---|---|
| Installer silent after 15 min | BMC console. If it's hung, power cycle: Debian boots, disks untouched |
| Disko fails to mount a filesystem | A stale signature from the old layout (see Open) |
| Installer lost after disko | Boot the recovery ISO over virtual media; redo steps 2–7 |
| New system up, no SSH | BMC console, log in as root, fix, `nixos-rebuild switch`. Doesn't boot: ISO, `disko --mode mount`, fix, nixos-install |
| A later upgrade breaks | BMC console, previous generation in systemd-boot. Not after the first install: there's none |

### Open

Each is the owner's call.
- BMC reach path with the tower down. A temporary Tailscale subnet route is recommended.
- Recovery ISO: upstream NixOS minimal (console only), or one built from host/ with admin's key and sshd on 8922.
- Disko stale signature: it formatted cleanly on the exact layout. If it fails on the tower, `blkdiscard` both
  drives and rerun step 3.
