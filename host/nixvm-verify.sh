#!/bin/sh
# Checks the nixvm build box. Run inside it: ssh <nixvm> 'sh -s' < nixvm-verify.sh
set -eu
. /etc/os-release
[ "$ID" = nixos ] && [ "$VERSION_ID" = 26.11 ] || { echo "FAIL: want NixOS 26.11, got $PRETTY_NAME"; exit 1; }
# Reason: NixOS VM tests need /dev/kvm in the box and the kvm system feature in nix
[ -c /dev/kvm ] || { echo "FAIL: no /dev/kvm (nested virt off?)"; exit 1; }
nix config show system-features | grep -qw kvm || { echo "FAIL: nix lacks the kvm system feature"; exit 1; }
nix eval --raw nixpkgs#hello.pname >/dev/null || { echo "FAIL: flakes don't evaluate"; exit 1; }
echo "OK: $PRETTY_NAME, kvm, flakes"
