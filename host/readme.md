# host

The tower's own NixOS (otium ADR §13): sshd on 8922 by key only, Hoppy's wg0 (its public IPv4, default
route and only way in), docker, kvm and the GitLab runners, plus a root password for the BMC console. `flake.nix`
also builds the recovery ISO.

## Check

CI has no Nix runner yet, so the VM tests run on the tower itself, from a copy of host/ in admin's home:

```sh
nix flake check ./host   # tests/wg0.nix and tests/tower.nix
```

`tests/tower.nix` runs `tower.nix` without `tower-hardware.nix`, so no disks and no boot loader.

## Job passwords

Every job sees `/etc/environment`. To add one: `sudoedit /etc/environment`, then
`sudo systemctl restart gitlab-runner` while no job runs (a restart kills running jobs). Leave out PATH and the
names in toolset.nix's `env` (JAVA_HOME, ANDROID_HOME, ANDROID_SDK_ROOT, PKG_CONFIG_PATH, SSL_CERT_FILE,
KICAD9_SYMBOL_DIR): they'd override the toolset's.

## Recovery

The BMC, the recovery ISO and a reinstall from scratch: [`recovery.md`](recovery.md).
