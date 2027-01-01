# Recovery: the BMC, the recovery ISO and a reinstall

The tower's BMC (ASRock Rack X470D4U) is at 10.3.4.101 on the tower's LAN, 10.3.4.0/24, and answers only there:
from elsewhere, the laptop needs a machine on that LAN that routes 10.3.4.101, and the recovery ISO's 10.3.4.168,
to it. The BMC's firmware is never updated.

Commands run from the laptop, in the platform checkout, with `~/.secrets.env` loaded (`set -a; . ~/.secrets.env;
set +a`). `T` is SSH on 8922 by admin's key: the tower at 173.211.12.43, the ISO at 10.3.4.168.
```sh
T() { ssh -o BatchMode=yes -i ~/sb-mac.pem -p 8922 "$@"; }   # a function, so zsh runs it too
```

## ipmitool

The laptop's ipmitool (`sudo pacman -S ipmitool`) drives the BMC over lanplus. `-E` takes the password from the
environment, never the command line:
```sh
I() { IPMI_PASSWORD="$TOWER_BMC_PASSWORD" ipmitool -I lanplus -H 10.3.4.101 -U "$TOWER_BMC_USER" -E "$@"; }
I chassis power status                    # "Chassis Power is off" once a poweroff has finished
I chassis bootparam get 5                 # the next boot: "No override" unless set
I chassis bootdev cdrom options=efiboot   # the next boot only, from the virtual CD; the tower boots UEFI
I chassis power on
I chassis power cycle                     # a hung tower
```
Set the next boot right before `I chassis power on` or `power cycle`: the BMC drops it if no power-on or reset
follows within 60 s (IPMI spec).

## The console and the virtual CD

`https://10.3.4.101` in the laptop's browser, `TOWER_BMC_USER`; Remote Control opens the HTML5 console, where the
tower's text console is, on the BMC's own graphics. Its keyboard drops Shift and loses keys at random, even typed
slowly, so a password typed there can fail: retry, and use SSH by key wherever it answers.

CD Image: Browse File, `~/tower-iso/tower-recovery-*.iso`, Start Media. The BMC closes an idle console, and later
the web login: sign in again right before Start Media. It streams from the browser at about 400 KiB/s, with a stall
of 30 s or more every few minutes.

## The recovery ISO

Ours (`nix build ./host#iso`, a copy in `~/tower-iso`) answers as root by admin's key on 8922 at 10.3.4.168, fixed
next to DHCP's address. Flakes on, nouveau off. Upstream's minimal one in `~/tower-iso` is the spare: console only,
`sudo -i`, and `--extra-experimental-features 'nix-command flakes'` on each nix call.

Booting it: Start Media, `I chassis bootdev cdrom options=efiboot`, then `I chassis power on` (tower off) or
`I chassis power cycle` (hung). It answers at `T root@10.3.4.168` about 11 min later (firmware 45 s, GRUB over the
CD 2 min, initrd 1.5 min, userspace 5 min). Back: `T root@10.3.4.168 poweroff`, Stop Media once off,
`I chassis bootparam get 5` says "No override", `I chassis power on`.

## When it goes wrong

| If | Do |
|---|---|
| Admin doesn't answer on 8922 | BMC console, root with `TOWER_ROOT_PASSWORD`: are wg0 and sshd up? Fix, then `nixos-rebuild switch --flake <host/'s copy>#tower` |
| An upgrade breaks it | BMC console: the previous generation in systemd-boot's menu |
| It doesn't boot | Boot the ISO, copy host/ in (step 1 below), mount instead of disko, fix, rerun step 5, then step 7 |
| The disks are gone | Boot the ISO and reinstall, below |
| The BIOS settings are lost (CMOS cleared, F9, a new BIOS) | At the console, in BIOS setup, below |

If the BIOS settings are ever lost, set these three, save, and boot. Then from SSH, `/dev/kvm` exists and
`nix shell nixpkgs#ipmitool -c sudo ipmitool chassis status` says
`Power Restore Policy : always-on`.
- Advanced › CPU Configuration › SVM Mode: Enabled. Without it there's no KVM: no VM tests, no Android emulator.
- Advanced › Chipset Configuration › Restore AC Power Loss: Power On, so the tower starts by itself after a
  power cut.
- Boot › Boot Option #1: Linux Boot Manager (systemd-boot on the 3.6T drive).

Mount instead of disko, from the ISO:
`T root@10.3.4.168 '"$(nix build --no-link --print-out-paths /root/host#nixosConfigurations.tower.config.system.build.mountScript)"'`

## Reinstall from the ISO

Disko erases both NVMe drives.

1. Copy host/ in: `tar -cf - host | T root@10.3.4.168 'tar -C /root -xf -'`
2. Read the drives' model, serial and size and compare them by eye with these; on any difference, stop:
   `PCIe SSD  21042640000184  3.6T` and `Samsung SSD 970 EVO Plus 1TB  S59ANM0R302982Z  931.5G`.
   ```sh
   T root@10.3.4.168 'lsblk -d -o MODEL,SERIAL,SIZE /dev/nvme0n1 /dev/nvme1n1'
   ```
3. Disko. If it fails on a stale signature, `blkdiscard` both drives and rerun it.
   ```sh
   T root@10.3.4.168 '"$(nix build --no-link --print-out-paths /root/host#nixosConfigurations.tower.config.system.build.diskoScript)"'
   T root@10.3.4.168 'lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINTS; findmnt /mnt/boot'   # vfat on /mnt/boot
   ```
4. Under /mnt, root-owned with their modes (runner.nix hands the runner's files to it), what exists only on the
   tower:
   - From a backup: `/etc/environment`, `/etc/fdroid.env`, `/srv/fdroid`, `/opt/arcnode/arcnode-ems-release.keystore`,
     the runner's `/var/lib/gitlab-runner/.ssh` and `.gitconfig`, and `/srv/rom/zips/FP6` (3 h to remake).
   - From `s3://otium-signing-keys`, which also holds `otium-release.jks` and its `.password`: `/srv/rom/keys`
     from `rom-keys.tar.gz` (never remade once a phone trusts them), and `/srv/fdroid/keystore.p12` from
     `fdroid-store.p12`, with `/etc/fdroid.env`'s two `FDROID_*_PASS` lines in `fdroid-store.password`.
   - Reissued: `/etc/wireguard/wg0.key`, a new key whose public half Hoppy's end of wg0 gets, and for each runner
     in cfg.nix `/etc/gitlab-runner/<name>.env` (0600) with `CI_SERVER_URL=https://gitlab.com` and a new
     `CI_SERVER_TOKEN=glrt-…` from GitLab.
   - Reissued: `/etc/ota.env` (0600), with a new key of the IAM user `otium-ota-publisher` as `AWS_ACCESS_KEY_ID` and
     `AWS_SECRET_ACCESS_KEY` (`aws iam create-access-key --user-name otium-ota-publisher`), for `delivery/publish_ota.py`.

   Then root's password, hashed here so it never shows on a command line:
   ```sh
   printf '%s\n' "$TOWER_ROOT_PASSWORD" | openssl passwd -6 -stdin | T root@10.3.4.168 'install -D -m 600 /dev/stdin /mnt/etc/root-password.hash'
   ```
5. Install. It's done when the log ends with `installation finished!`; it repeats safely.
   ```sh
   T root@10.3.4.168 'nohup nixos-install --flake /root/host#tower --no-root-passwd > /root/install.log 2>&1 &'
   while T root@10.3.4.168 'pgrep -f "[n]ixos-install" >/dev/null'; do sleep 60; done   # [n]: never matches this check's own shell
   T root@10.3.4.168 'tail -1 /root/install.log'
   ```
6. New host key, made here so its fingerprint arrives over an SSH session we already trust:
   ```sh
   T root@10.3.4.168 'ssh-keygen -q -t ed25519 -N "" -f /mnt/etc/ssh/ssh_host_ed25519_key && ssh-keygen -lf /mnt/etc/ssh/ssh_host_ed25519_key.pub'
   ```
7. Stop Media, then `T root@10.3.4.168 reboot`. Then `ssh-keygen -R '[173.211.12.43]:8922'`, and on the first
   login as admin accept only the fingerprint from step 6.

## After an install

As gitlab-runner (`ssh -p 8922 gitlab-runner@173.211.12.43`), what the repos' jobs expect that NixOS doesn't make:
```sh
rustup default 1.98.1                                  # on a fresh rustup, the first toolchain installed is the default
rustup toolchain install nightly --component rust-src  # the ESP32 repos' std builds
# the AVD the React Native repos' Detox tests boot: pixel_6, 1536M, 6 GB data, no GPU
echo no | $ANDROID_HOME/cmdline-tools/*/bin/avdmanager create avd -n Pixel_6_API_33 -d pixel_6 \
  -k 'system-images;android-33;google_apis_playstore;x86_64'
sed -i -E 's/^hw.ramSize=.*/hw.ramSize=1536M/; s/^disk.dataPartition.size=.*/disk.dataPartition.size=6442450944/;
  s/^hw.gpu.enabled=.*/hw.gpu.enabled=no/' ~/.android/avd/Pixel_6_API_33.avd/config.ini
```

Then check, in order:
1. SSH as admin and as gitlab-runner lands in zsh with its emoji prompt.
2. wg0: `sudo wg show wg0 latest-handshakes` is recent.
3. docker: `docker run --rm hello-world`.
4. The mirror key: as gitlab-runner, `ssh -T git@github.com` greets it by name.
5. Runners: `sudo grep -c '^CI_SERVER_TOKEN=glrt-' /etc/gitlab-runner/*.env` counts 1 each, and each logs
   "is valid" in `journalctl -u gitlab-runner`.
6. F-Droid: `sudo systemctl start fdroid-publish`, then `systemctl show -p Result fdroid-publish` says
   `Result=success`, and from the laptop `delivery/check.py` passes. A failed run is tried again every 5 minutes;
   `journalctl -u fdroid-publish` says why it failed.
7. GPUs: `docker run --rm --device nvidia.com/gpu=all ubuntu nvidia-smi -L` lists both RTX 3060s.
8. From outside, only SSH answers: `nmap -Pn -sT -p- --open -T4 --max-retries 1 --min-rate 2000 173.211.12.43`
   lists `8922/tcp` alone.
