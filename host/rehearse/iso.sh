#!/bin/sh
# Runs on nixvm: boots the recovery ISO ($1) on the tower's LAN in miniature: the tower's MAC, 10.3.4.0/24 with
# the gateway and DHCP at 10.3.4.1 handing out another address. nixvm's 127.0.0.1:18923 reaches 10.3.4.168:8922.
set -eu
cd "$(dirname "$0")"
P=github:NixOS/nixpkgs/278fc0985ac9e8660f513971a9192699f0b63dd1
q=$(nix build --no-link --print-out-paths $P#qemu_kvm)/bin
ovmf=$(nix build --no-link --print-out-paths $P#OVMF.fd)/FV
[ ! -f iso.pid ] || kill "$(cat iso.pid)" 2>/dev/null || true
sleep 1
rm -f iso-vars.fd iso-serial.log iso.pid
install -m 644 "$ovmf"/OVMF_VARS.fd iso-vars.fd
"$q"/qemu-system-x86_64 -enable-kvm -cpu host -machine q35 -smp 2 -m 3G \
  -drive if=pflash,format=raw,readonly=on,file="$ovmf"/OVMF_CODE.fd -drive if=pflash,format=raw,file=iso-vars.fd \
  -drive file="$1",media=cdrom,readonly=on \
  -netdev user,id=n0,net=10.3.4.0/24,host=10.3.4.1,dhcpstart=10.3.4.50,hostfwd=tcp:127.0.0.1:18923-10.3.4.168:8922 \
  -device virtio-net-pci,netdev=n0,mac=d0:50:99:dd:4a:5a \
  -display none -serial file:iso-serial.log -daemonize -pidfile iso.pid
echo "started: pid $(cat iso.pid)"
