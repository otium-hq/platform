# host

The tower's own NixOS (otium ADR §13): sshd on 8922 by key only, Hoppy's wg0 (its public IPv4 and default
route), Tailscale onto the house, docker, kvm, NVIDIA and the GitLab runners. `flake.nix` also builds the kexec
installer that reinstalls the tower, and nixvm, the NixOS build box that runs on the tower until the wipe.

## Check

CI has no Nix runner yet, so the VM tests run on nixvm:

```sh
nix flake check ./host   # tests/wg0.nix and tests/tower.nix
```

`tests/tower.nix` runs `tower.nix` without `tower-hardware.nix`: no disks, no NVIDIA.

## Wipe and reinstall

Kexec into an installer that keeps wg0 up, so SSH survives. Then disko, the restore tree, nixos-install.
Rehearsed end to end on a copy of the tower's Debian with its exact disk layout: SSH back from the installer in
32–62 s, nixos-install 12 min, SSH back after the reboot in 28 s.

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

1. `nix flake check ./host` is green on nixvm, and each repo's pipeline is proven on nixvm's runner toolset.
2. fdroid.otium.run and ota.otium.run serve from CloudFront, not the tower.
3. The 12-20 backup opens: `host/restore.sh` unpacks it into a fresh dir. A fresh `host/backup.sh` on the day
   captures anything newer on the keep list.
4. The kexec tarball and both backup archives are on the laptop. nixvm dies with the wipe.
5. BMC: logged in, and an ISO mounts over virtual media through the path we'd use with the tower down, not
   through the tower. The recovery ISO is ready (see Open).
6. This runbook ran literally against the rehearsal VM, start to finish.
7. Rob is on standby for the window. The owner has fresh glrt- tokens for both runners and can approve a
   Tailscale login.

The owner says go before step 1 (kexec) and again before step 3 (disko): both are one-way.

### Steps

Run from the laptop, in the platform checkout. `T` is the tower over Hoppy's wg0: the same address throughout.

```sh
T='ssh -o BatchMode=yes -i ~/sb-mac.pem -p 8922'
B=~/tower-backup                         # backup.sh's dest dir
host/backup.sh "$B"                      # on the day; writes tower-<ts> and work-<ts> plus .sha256
host/restore.sh "$B"/tower-<ts>.tar.gz ~/tower-tree
```

1. Kexec. The installer gets admin's authorized key as root's, Debian's SSH host keys and wg0's key, so the same
   `known_hosts` entry still matches.
   ```sh
   $T admin@173.211.12.43 'sudo tar -C /root -xzf - && sudo /root/kexec/run' < nixos-kexec-installer-x86_64-linux.tar.gz
   until $T -o ConnectTimeout=5 root@173.211.12.43 'grep -q Zokor /etc/os-release'; do sleep 10; done
   ```
   Never stop wg-quick-wg0 in the installer. It carries SSH and the default route.
2. Copy host/ in: `tar -cf - host | $T root@173.211.12.43 'tar -C /root -xf -'`
3. Disko. This erases both NVMe drives.
   ```sh
   $T root@173.211.12.43 '"$(nix build --no-link --print-out-paths /root/host#nixosConfigurations.tower.config.system.build.diskoScript)"'
   $T root@173.211.12.43 'lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINTS; findmnt /mnt/boot'   # vfat on /mnt/boot
   ```
4. Restore tree: `tar -C ~/tower-tree -cf - . | $T root@173.211.12.43 'tar -C /mnt --no-same-owner --no-overwrite-dir -xf -'`
5. Install. It's done when the log ends with `installation finished!`.
   ```sh
   $T root@173.211.12.43 'nohup nixos-install --flake /root/host#tower --no-root-passwd > /root/install.log 2>&1 &'
   while $T root@173.211.12.43 'pgrep -f nixos-install >/dev/null'; do sleep 60; done
   $T root@173.211.12.43 'tail -1 /root/install.log'
   ```
6. New host key, made here so its fingerprint arrives over an SSH session we already trust (not rehearsed):
   ```sh
   $T root@173.211.12.43 'ssh-keygen -q -t ed25519 -N "" -f /mnt/etc/ssh/ssh_host_ed25519_key && ssh-keygen -lf /mnt/etc/ssh/ssh_host_ed25519_key.pub'
   ```
7. Reboot: `$T root@173.211.12.43 reboot`. Then `ssh-keygen -R '[173.211.12.43]:8922'`, and on the first login
   as admin accept only the fingerprint from step 6.

### Checks, in order

1. `nvidia-smi` lists both 3060s, and `nvidia-container-toolkit-cdi-generator` is active. Docker requires that
   unit (upstream's `requiredBy`), and the runners require docker. So a GPU failure stops CI while SSH and wg0
   stay up. Fallback: `open = false` in `tower-hardware.nix`, then `nixos-rebuild switch`.
2. docker is active: `docker run --rm --device nvidia.com/gpu=all ubuntu nvidia-smi`.
3. wg0: `sudo wg show wg0 latest-handshakes` is recent.
4. Tailscale: `sudo tailscale up --accept-routes`; the owner approves the login.
5. Runners (not rehearsed): for each name in `cfg.nix` runners, write `/etc/gitlab-runner/<name>.env` (root,
   0600) with `CI_SERVER_URL=https://gitlab.com` and `CI_SERVER_TOKEN=<glrt- token>`. Then run
   `sudo systemctl restart gitlab-runner`. A pipeline per repo goes green.
6. The restored files are in place: `/srv/fdroid/keystore.p12` and `/etc/arcnode-release.env` (0600).

### If it goes wrong

| Where | Do |
|---|---|
| Installer silent after 15 min | BMC console. If it's hung, power cycle: Debian boots, disks untouched |
| Disko fails to mount a filesystem | A stale signature from the old layout (see Open) |
| Installer lost after disko | Boot the recovery ISO over virtual media; redo steps 2–7 |
| New system up, no SSH | The console can't log in (no passwords): ISO, `disko --mode mount`, fix, nixos-install |
| A later upgrade breaks | BMC console, previous generation in systemd-boot. Not after the first install: there's none |

### Open

Each is the owner's call.
- BMC reach path with the tower down. A temporary Tailscale subnet route is recommended.
- Recovery ISO: upstream NixOS minimal (console only), or one built from host/ with admin's key and sshd on 8922.
- Console login: key-only (no passwords), or a root password kept as a secret for the BMC console.
- Disko stale signature: it formatted cleanly on the exact layout. If it fails on the tower, `blkdiscard` both
  drives and rerun step 3.
