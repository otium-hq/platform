# host

The tower's own NixOS (otium ADR §13): sshd on 8922 by key only, Hoppy's wg0 (its public IPv4 and only way in;
its own downloads take the site's line, where only the LAN opens connections), docker, kvm and the GitLab runners,
plus a root password for the BMC console. It also runs the owner's home: homecloud's server, which `home.nix`
keeps out of CI's slice, and its model, which `model.nix` runs on both GPUs at `172.17.0.1:18080`: anything on the
tower reaches it, CI's jobs too, nothing outside does.
`flake.nix` also builds the recovery ISO.

## Check

CI has no Nix runner yet, so the VM tests run on the tower itself, from a copy of host/ in admin's home:

```sh
nix flake check ./host   # tests/wg0.nix, tests/tower.nix, tests/fdroid.nix, tests/model.nix and tests/home.nix
```

While CI runs, a test runs this way only, one at a time, in a store of its own: through the Nix daemon its VMs
would land in ci.slice, where running short kills the biggest process, a build. Here it gets 12G, and if the whole
tower runs short it's the first thing killed. Its first run fills ~/test-store with the whole toolset, over 100 GB:

```sh
systemd-run --user --scope -p MemoryMax=12G -p CPUQuota=800% choom -n 1000 -- \
  nix flake check --store ~/test-store --max-jobs 1 --cores 8 ./host
```

`tests/tower.nix` runs `tower.nix` without `tower-hardware.nix`, so no disks and no boot loader. `tests/home.nix`
runs it with homecloud's server and `home.nix`, a relay and a phone: the apps answer through the tunnel, and a job
that eats all the memory or fills the disk (`limits.nix`) doesn't stop the home. `tests/fdroid.nix` runs the real
`fdroid/publish.sh` on APKs from f-droid.org with a throwaway key; only `s3cmd` is a stand-in. `tests/model.nix`
runs `model.nix` with a stand-in server in place of llama.cpp and the model, which need GPUs and 20 GB.

## Deploy

From a copy of host/ on the tower, while no job runs. A change that only needs a restart of services:
`sudo nixos-rebuild switch --flake ./host#tower`. After a change of Caddy's CA, also `sudo systemctl restart caddy`:
a reload keeps the certificates it has, since Caddy counts one public CA the same as another. After a change of the
toolset, also `sudo systemctl restart gitlab-runner` while no job runs: a switch only reloads the runner, which
takes its new runners but keeps the environment it started with, so jobs would still get the old tools. A change to the
kernel, its modules or the boot boots once first, under the BMC's watchdog. If the new system hangs, or comes up
without wg0 or sshd, nobody can stop the timer: 15 min after it's armed the BMC hard-resets the tower, and the
boot lands back on the running system. A restart doesn't stop the timer; firing does, so it resets only once:

```sh
W() { sudo "$(nix build --no-link --print-out-paths --inputs-from ./host nixpkgs#ipmitool)/bin/ipmitool" mc watchdog "$@"; }
old=$(bootctl status | sed -n 's/.*Current Entry: //p')
sudo nixos-rebuild boot --flake ./host#tower
new=$(sudo sed -n 's/^default //p' /boot/loader/loader.conf)   # /boot is root's alone
W set timeout=900 use=sms action=reset clear=sms && W reset
sudo bootctl set-default "$old" && sudo bootctl set-oneshot "$new" && sudo systemctl reboot
# back up: define W again, recovery.md's checks, stop the timer, then the new entry becomes the default again
W off
sudo bootctl set-default ""
```

Not back 15 min after arming: the reset follows, and the old system answers about a minute later. `W get` then shows
`Timer Expiration Flags: (0x10)`, the only trace of a firing: the BMC's event log doesn't record it.

## Job passwords

Every job sees `/etc/environment`. To add one: `sudoedit /etc/environment`, then
`sudo systemctl restart gitlab-runner` while no job runs (a restart kills running jobs). Leave out PATH and the
names in toolset.nix's `env` (JAVA_HOME, ANDROID_HOME, ANDROID_SDK_ROOT, PKG_CONFIG_PATH, SSL_CERT_FILE,
KICAD9_SYMBOL_DIR): they'd override the toolset's.

## Recovery

The BMC, the recovery ISO and a reinstall from scratch: [`recovery.md`](recovery.md).
