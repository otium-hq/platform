#!/bin/sh
# Pulls what must survive the tower's wipe into one archive on this machine. Never prints secrets.
# Usage: host/backup.sh <dest dir>   (restore: host/readme.md, "Wipe and reinstall")
set -eu

TOWER=admin@173.211.12.43
TOWER_PORT=8922
TOWER_KEY=~/sb-mac.pem
# Reason: relative to /, so the archive unpacks straight into nixos-anywhere's --extra-files tree
KEEP="etc/wireguard
etc/gitlab-runner/config.toml
etc/ssh/ssh_host_ed25519_key
etc/ssh/ssh_host_ed25519_key.pub
etc/ssh/ssh_host_rsa_key
etc/ssh/ssh_host_rsa_key.pub
etc/ssh/ssh_host_ecdsa_key
etc/ssh/ssh_host_ecdsa_key.pub
var/lib/tailscale
srv/fdroid/keystore.p12
home/admin/fdroid/keystore.p12
etc/fdroid.env
etc/environment
opt/arcnode/arcnode-ems-release.keystore"

dest=$1
umask 077
mkdir -p "$dest"
out="$dest/tower-$(date +%Y%m%d-%H%M%S).tar.gz"

# shellcheck disable=SC2086 # KEEP is a newline list of paths without spaces
ssh -o BatchMode=yes -i "$TOWER_KEY" -p "$TOWER_PORT" "$TOWER" "sudo tar -C / -czf - $(echo $KEEP)" > "$out"

listing=$(tar -tzf "$out")
for p in $KEEP; do
  echo "$listing" | grep -qx -e "$p" -e "$p/" || { echo "FAIL: $p missing from $out"; exit 1; }
done
(cd "$dest" && sha256sum "$(basename "$out")" > "$(basename "$out").sha256")
echo "OK: $(echo "$KEEP" | wc -l) paths in $out ($(du -h "$out" | cut -f1))"
