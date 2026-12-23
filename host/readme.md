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

The runbook that reinstalls the tower, with its gates and its rehearsal, is [`wipe.md`](wipe.md).
