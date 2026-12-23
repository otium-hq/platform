#!/bin/sh
# Runs on nixvm: boots today's tower in miniature (UEFI, Debian 12, the tower's two NVMe drives by model and serial)
# with nixvm's 127.0.0.1:18922 forwarded to its 8922, and its screen readable through monitor.sock. Fresh disks
# every run.
set -eu
cd "$(dirname "$0")"
P=github:NixOS/nixpkgs/278fc0985ac9e8660f513971a9192699f0b63dd1
q=$(nix build --no-link --print-out-paths $P#qemu_kvm)/bin
ovmf=$(nix build --no-link --print-out-paths $P#OVMF.fd)/FV
[ -f debian.qcow2 ] || curl -fsSL -o debian.qcow2 https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-genericcloud-amd64.qcow2
[ ! -f qemu.pid ] || kill "$(cat qemu.pid)" 2>/dev/null || true
sleep 1
rm -f os.qcow2 big.qcow2 small.qcow2 vars.fd seed.iso serial.log qemu.pid monitor.sock
"$q"/qemu-img create -q -f qcow2 -b debian.qcow2 -F qcow2 os.qcow2 20G
"$q"/qemu-img create -q -f qcow2 big.qcow2 80G
"$q"/qemu-img create -q -f qcow2 small.qcow2 30G
install -m 644 "$ovmf"/OVMF_VARS.fd vars.fd
nix run $P#cloud-utils -- cloud-localds seed.iso user-data meta-data 2>/dev/null || "$(nix build --no-link --print-out-paths $P#cloud-utils)"/bin/cloud-localds seed.iso user-data meta-data
"$q"/qemu-system-x86_64 -enable-kvm -cpu host -machine q35 -smp 8 -m 12G \
  -drive if=pflash,format=raw,readonly=on,file="$ovmf"/OVMF_CODE.fd -drive if=pflash,format=raw,file=vars.fd \
  -drive file=os.qcow2,if=virtio,format=qcow2 -drive file=seed.iso,if=virtio,format=raw,readonly=on \
  -drive file=big.qcow2,if=none,id=big,format=qcow2 -device nvme,drive=big,serial=21042640000184,model="PCIe SSD" \
  -drive file=small.qcow2,if=none,id=small,format=qcow2 -device nvme,drive=small,serial=S59ANM0R302982Z,model="Samsung SSD 970 EVO Plus 1TB" \
  -netdev user,id=n0,hostfwd=tcp:127.0.0.1:18922-:8922 -device virtio-net-pci,netdev=n0 \
  -display none -serial file:serial.log -monitor unix:monitor.sock,server,nowait -daemonize -pidfile qemu.pid
echo "started: pid $(cat qemu.pid)"
