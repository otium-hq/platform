# Recovery: the BMC and the recovery ISO

The tower's BMC (ASRock Rack X470D4U) is at 10.3.4.101 on the tower's LAN, 10.3.4.0/24. With the tower down, the
laptop reaches it, and the tower's LAN address 10.3.4.168, through Rob's computer on that LAN, which routes both
into the owner's tailnet. Nobody is on site: that computer stays on and awake through the window. Gate 5 of
[`wipe.md`](wipe.md) tests the whole path with the tower up.

## Reach

1. Rob's computer, set up once: Debian on the tower's LAN, sleep masked. Tailscale's install, then the route:
   ```sh
   curl -fsSL https://tailscale.com/install.sh | sh
   echo 'net.ipv4.ip_forward = 1' | sudo tee -a /etc/sysctl.d/99-tailscale.conf && sudo sysctl -p /etc/sysctl.d/99-tailscale.conf
   sudo tailscale up --advertise-routes=10.3.4.101/32,10.3.4.168/32
   ```
   It prints a login URL: the owner opens it and logs in, so the computer joins the owner's tailnet.
2. The owner approves both routes: admin console, Machines, Rob's computer, Edit subnet routes, tick, Save.
3. The laptop takes routes only for the test and the window. At home its own LAN, 10.0.0.0/24, is a tailnet route
   too (the owner's router): that LAN and its DNS stay off Tailscale. Then the BMC, the LAN and the internet answer:
   ```sh
   sudo tailscale up --accept-routes
   sudo tailscale set --accept-dns=false && sudo ip rule add to 10.0.0.0/24 lookup main priority 5200
   curl -skI https://10.3.4.101/ | head -1                      # the BMC
   ping -c1 10.0.0.1 && curl -sI https://gitlab.com | head -1   # the laptop's own LAN, and the internet
   ```
   On another network the rule is for that LAN, and only if it's a tailnet route too. A reboot drops the rule.
   After the window: `sudo ip rule del priority 5200; sudo tailscale set --accept-routes=false --accept-dns=true;
   sudo tailscale down` here, `sudo tailscale down` on Rob's computer, and the owner removes it from the tailnet.

## ipmitool

The laptop's ipmitool (`sudo pacman -S ipmitool`) drives the BMC over lanplus. With `~/.secrets.env` loaded
(`set -a; . ~/.secrets.env; set +a`), `-E` takes the password from the environment, never the command line:
```sh
I() { IPMI_PASSWORD="$TOWER_BMC_PASSWORD" ipmitool -I lanplus -H 10.3.4.101 -U "$TOWER_BMC_USER" -E "$@"; }
I chassis power status                    # "Chassis Power is off" once a poweroff has finished
I chassis bootparam get 5                 # the next boot: "No override" unless set
I chassis bootdev cdrom options=efiboot   # the next boot only, from the virtual CD; the tower boots UEFI
I chassis power on
I chassis power cycle                     # a hung tower
```
Set the next boot with the tower off, right before `I chassis power on`: the BMC drops it if no power-on or reset
follows within 60 s (IPMI spec), and Debian takes 70 s to power off cleanly.

## The BMC test (gate 5)

1. `I chassis bootparam get 5` answers.
2. `https://10.3.4.101` in the laptop's browser, `TOWER_BMC_USER`. Its firmware is never updated.
3. Remote Control, the HTML5 console: the tower's text console is on the BMC's own graphics. CD Image: Browse File,
   `~/tower-iso/tower-recovery-*.iso`, Start Media. The BMC closes an idle console, and later the web login: sign
   in again right before Start Media. It streams from the laptop's browser through Tailscale at about 400 KiB/s,
   bound by each request's round trip (65 ms), with a stall of 30 s or more every few minutes. The running Debian
   sees it, no reboot: `T admin@173.211.12.43 'lsblk -S -o NAME,TRAN,VENDOR,MODEL'` lists a USB CD-ROM, and
   `T admin@173.211.12.43 'sudo dd if=/dev/sr0 of=/dev/null bs=1M count=256 iflag=direct'` (lsblk's name) its speed.
4. Stop Media.
5. One restart into the ISO and back, with the owner's yes, the runners paused and no CI job running, nixvm shut
   down first. Start Media, `T admin@173.211.12.43 'sudo systemctl poweroff'`, `I chassis power status` until
   off, `I chassis bootdev cdrom options=efiboot`, `I chassis power on`. It answers at `T root@10.3.4.168` about
   11 min later (firmware 45 s, GRUB over the CD 2 min, initrd 1.5 min, userspace 5 min; 225 MB read): `lsblk`
   only, nothing mounted. Back: `T root@10.3.4.168 poweroff`, Stop Media once off, `I chassis bootparam get 5`
   says "No override", `I chassis power on`, and Debian answers on 8922 a minute later.

Debian after any restart: postgres and redis bind docker0's 172.17.0.1, which doesn't exist yet when they start,
and the GPU containers start before their CDI spec. Then
`T admin@173.211.12.43 'sudo systemctl restart postgresql@15-main redis-server && sudo docker start comfyui-comfyui-1 speech-calls-1'`.

Our ISO answers as root by admin's key on 8922 at 10.3.4.168, fixed next to DHCP's address: the router's leases
follow the client ID, so DHCP gives the ISO 10.3.4.187, not Debian's .168. Flakes on, nouveau off. Upstream's minimal one in `~/tower-iso` is the spare: console only, `sudo -i`, and
`--extra-experimental-features 'nix-command flakes'` on each nix call.

## When it goes wrong

Kexec, disko and the reboot are the points of no return, and each fallback needs the BMC console and the recovery
ISO. Booting the ISO: Start Media, `I chassis bootdev cdrom options=efiboot`, `I chassis power cycle` within the
minute. It answers about 11 min later at its fixed LAN address through Rob's computer: `T root@10.3.4.168`.

| After | If | Do |
|---|---|---|
| 1 Kexec | No answer on 8922 in 15 min | BMC console: the installer logs root in by itself. wg0 down: `systemctl restart wg-quick-wg0`, read its journal. Hung: `I chassis power cycle`; Debian boots, disks untouched |
| 3 Disko | It fails to mount a filesystem | A stale signature from the old layout (wipe.md, Open) |
| 3 Disko | Step 5 doesn't end with `installation finished!` | Read `/root/install.log`, fix, rerun step 5: nixos-install repeats safely |
| 3 Disko | The installer is lost | Boot the recovery ISO, copy host/ in (step 2 at the LAN address), mount instead of step 3, then 4–7 |
| 7 Reboot | Admin doesn't answer on 8922 in 10 min | BMC console, root with `TOWER_ROOT_PASSWORD`: are wg0 and sshd up? Fix, `nixos-rebuild switch` |
| 7 Reboot | It doesn't boot | Boot the recovery ISO, copy host/ in, mount, fix, rerun 5–7 |
| A later upgrade | It breaks | BMC console, the previous generation in systemd-boot. Not after the first install: there's none |

Mount instead of disko, from the ISO:
`T root@10.3.4.168 '"$(nix build --no-link --print-out-paths /root/host#nixosConfigurations.tower.config.system.build.mountScript)"'`
