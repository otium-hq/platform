# Recovery: the BMC and the recovery ISO

The tower's BMC (ASRock Rack X470D4U) is at 10.3.4.101 on the tower's LAN, 10.3.4.0/24. With the tower down, the
laptop reaches it, and the tower's own LAN address 10.3.4.168, through Rob's computer on that LAN, which routes
both into the owner's tailnet for the window. Gate 5 of [`wipe.md`](wipe.md) tests the whole path with the tower up.

## Reach

1. Rob, on his Debian computer on the tower's LAN, sleep off for the window. Tailscale's install, then the route:
   ```sh
   curl -fsSL https://tailscale.com/install.sh | sh
   echo 'net.ipv4.ip_forward = 1' | sudo tee -a /etc/sysctl.d/99-tailscale.conf && sudo sysctl -p /etc/sysctl.d/99-tailscale.conf
   sudo tailscale up --advertise-routes=10.3.4.101/32,10.3.4.168/32
   ```
   It prints a login URL: the owner opens it and logs in, so the computer joins the owner's tailnet.
2. The owner approves both routes: admin console, Machines, Rob's computer, Edit subnet routes, tick, Save.
3. The laptop takes routes only for the test and the window: the owner's router also advertises 10.0.0.0/24, the
   laptop's own LAN, which could then go through Tailscale. Right after, the LAN and the internet must still work:
   ```sh
   sudo tailscale up --accept-routes
   curl -skI https://10.3.4.101/ | head -1                      # the BMC
   ping -c1 10.0.0.1 && curl -sI https://gitlab.com | head -1   # the laptop's own LAN, and the internet
   ```
   After the window: `sudo tailscale set --accept-routes=false` here, `sudo tailscale down` on Rob's computer, and
   the owner removes it from the tailnet.

## The BMC test (gate 5)

1. `https://10.3.4.101` in the laptop's browser, the BMC login. Its firmware is never updated.
2. Remote Control, the HTML5 console. CD Image: Browse File, `~/tower-iso/tower-recovery-*.iso`, Start Media. It
   streams from the browser's machine: over the WAN that's slow, so Rob keeps a copy of both ISOs to mount from his
   browser on the LAN. The running Debian sees it, no reboot:
   `T admin@173.211.12.43 'lsblk -S -o NAME,TRAN,VENDOR,MODEL'` lists a USB CD-ROM.
3. Next boot: `curl -sk -u <BMC user> https://10.3.4.101/redfish/v1/Systems/Self` names the boot override's
   targets in `BootSourceOverrideTarget@Redfish.AllowableValues`; `Cd` must be one. If not, only a reboot into the
   ISO and back proves it, and that's the owner's call.
4. Stop Media.

Our ISO answers as root by admin's key on 8922 with flakes on. Upstream's minimal one in `~/tower-iso` is the spare:
console only, `sudo -i`, and `--extra-experimental-features 'nix-command flakes'` on each nix call.

## When it goes wrong

Kexec, disko and the reboot are the points of no return, and each fallback needs the BMC console and the recovery
ISO. Booted from the ISO, the tower answers on its LAN address through Rob's route: `T root@10.3.4.168`.

| After | If | Do |
|---|---|---|
| 1 Kexec | No answer on 8922 in 15 min | BMC console: the installer logs root in by itself. wg0 down: `systemctl restart wg-quick-wg0`, read its journal. Hung: power cycle; Debian boots, disks untouched |
| 3 Disko | It fails to mount a filesystem | A stale signature from the old layout (wipe.md, Open) |
| 3 Disko | Step 5 doesn't end with `installation finished!` | Read `/root/install.log`, fix, rerun step 5: nixos-install repeats safely |
| 3 Disko | The installer is lost | Boot the recovery ISO, copy host/ in (step 2 at the LAN address), mount instead of step 3, then 4–7 |
| 7 Reboot | Admin doesn't answer on 8922 in 10 min | BMC console, root with `TOWER_ROOT_PASSWORD`: are wg0 and sshd up? Fix, `nixos-rebuild switch` |
| 7 Reboot | It doesn't boot | Boot the recovery ISO, copy host/ in, mount, fix, rerun 5–7 |
| A later upgrade | It breaks | BMC console, the previous generation in systemd-boot. Not after the first install: there's none |

Mount instead of disko, from the ISO:
`T root@10.3.4.168 '"$(nix build --no-link --print-out-paths /root/host#nixosConfigurations.tower.config.system.build.mountScript)"'`
