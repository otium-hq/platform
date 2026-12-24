# Rehearsal (wipe.md, gate 6)

Today's tower in miniature, on nixvm: Debian 12 on UEFI, the tower's two NVMe drives by model and serial (smaller)
in its old LVM layout, sshd on 8922, wg0 with a throwaway key. Fresh disks every run.

1. On nixvm, with start.sh, user-data and meta-data copied to `/root/rehearse/vm`:
   `systemd-run --scope -p CPUQuota=800% -p MemoryMax=13G /root/rehearse/vm/start.sh`. It answers once
   `/var/lib/old-layout-ready` exists on the VM. Its drives grow to 52 GB by the end of the install: `df -h /` on
   nixvm shows 60 GB free first, or the install dies on a read-only /mnt.
2. On the laptop, in a fresh copy of the platform checkout (`git archive HEAD | tar -x -C <dir>`):
   `. host/rehearse/env.sh`, `mkdir ~/otium-backups`, put the kexec tarball in it (gate 4), then
   `ssh -i ~/sb-mac.pem -p 8922 admin@rehearsal.invalid 'sudo sh -s' < host/rehearse/seed.sh`.
3. Run wipe.md word for word, from Steps to the first pipelines, in `sh`. These are the only differences:
   - 173.211.12.43 reads `rehearsal.invalid`, in wipe.md's commands and in backup.sh's `TOWER` (edit the copy).
     env.sh's ssh config routes that name to the VM and refuses the real address.
   - glab is env.sh's stub: it logs each call and answers as GitLab would, never reaching it.
     `TOWER_ROOT_PASSWORD` is a dummy, and the VM holds seed.sh's dummy keep and work files.
   - `systemctl stop wg-quick-wg0` in the installer before step 3, and on the new system after check 2: the
     throwaway key blackholes IPv4, and github.com has no IPv6. Never on the tower.
   - After step 1, the installer's screen, as the BMC console would show it: on nixvm
     `echo 'screendump /root/rehearse/vm/tty1.png -f png' | nix run github:NixOS/nixpkgs/278fc0985ac9e8660f513971a9192699f0b63dd1#socat -- - UNIX-CONNECT:/root/rehearse/vm/monitor.sock`;
     tty1.png shows root logged in on tty1.
   - Step 7's first login accepts the new key by itself; compare
     `ssh-keygen -lF '[rehearsal.invalid]:8922' -f <env.sh's dir>/known_hosts` with step 6's fingerprint.
   - Dummy keys and tokens can't pass check 2's handshake, check 4's greeting, or check 6's runner start (GitLab
     refuses the tokens). First pipelines 2–5 need the real runners and boards. The two nmap scans are skipped:
     `rehearsal.invalid` is only an ssh name, and the VM answers only on its forwarded port.

   Anything else the text doesn't say: fix wipe.md, and note it.
4. Stop the VM: `kill "$(cat /root/rehearse/vm/qemu.pid)"` on nixvm.
5. The recovery ISO on the tower's LAN in miniature, its DHCP handing out 10.3.4.50: with `iso.sh` copied next to
   start.sh, on nixvm `systemd-run --scope -p MemoryMax=4G /root/rehearse/vm/iso.sh <the ISO>`. Within a few
   minutes, from the laptop, this logs in by key at 10.3.4.168, and `ip -4 -br addr` lists 10.3.4.168/24 and
   10.3.4.50/24 (no `%h:%p` in the inner jump: the outer ssh would put `iso:8922` there):
   ```sh
   ssh -o ProxyCommand='ssh -o ProxyCommand="ssh -i ~/sb-mac.pem -p 8922 -W 127.0.0.1:2222 admin@173.211.12.43" -o HostKeyAlias=nixvm -i ~/sb-mac.pem -p 2222 root@127.0.0.1 nc 127.0.0.1 18923' \
     -i ~/sb-mac.pem -p 8922 root@iso 'ip -4 -br addr'
   ```
   Then
   `kill "$(cat /root/rehearse/vm/iso.pid)"`.
