#!/bin/sh
# Turns backup.sh's tower archive into the tree copied onto the new tower's /mnt before nixos-install,
# in the layout host/ reads. Never prints secrets.
# Usage: host/restore.sh <tower-<ts>.tar.gz> <fresh dir>, with TOWER_ROOT_PASSWORD set (host/template-secrets.env)
set -eu

archive=$1
extra=$2
[ -n "${TOWER_ROOT_PASSWORD:-}" ] || { echo "FAIL: TOWER_ROOT_PASSWORD is unset (~/.secrets.env)"; exit 1; }
umask 077
(cd "$(dirname "$archive")" && sha256sum -c --quiet "$(basename "$archive").sha256")
[ ! -e "$extra" ] || { echo "FAIL: $extra exists; give a fresh dir"; exit 1; }
mkdir -p "$extra"
tar -C "$extra" -xzf "$archive"

# Reason: only the hash reaches the tower, for root's console login; printf is a builtin, so the password goes to
# openssl on stdin and never shows on a command line
printf '%s\n' "$TOWER_ROOT_PASSWORD" | openssl passwd -6 -stdin > "$extra/etc/root-password.hash"

# Reason: Debian's wg-quick keeps the key inline in wg0.conf (its privatekey file holds an unused one);
# host/ declares wg0 in Nix and reads only the key, from wg0.key
wg="$extra/etc/wireguard"
sed -n 's/^PrivateKey *= *//p' "$wg/wg0.conf" > "$wg/wg0.key"
[ -s "$wg/wg0.key" ] || { echo "FAIL: no PrivateKey in wg0.conf"; exit 1; }
rm "$wg/wg0.conf" "$wg/privatekey" "$wg/publickey"

# Reason: NixOS writes its own /etc/environment; Debian's held arcnode's release-key values (and other projects'
# secrets, which stay in the archive only)
grep '^ANDROID_RELEASE_' "$extra/etc/environment" > "$extra/etc/arcnode-release.env"
[ "$(wc -l < "$extra/etc/arcnode-release.env")" -eq 4 ] || { echo "FAIL: want 4 ANDROID_RELEASE_ values"; exit 1; }
rm "$extra/etc/environment"

# Reason: tar makes the parents (etc, srv, opt) under umask 077, and the copy onto /mnt would carry 0700 onto the
# new root's /etc; the secrets stay guarded by their own 0600 and etc/wireguard's 0700
find "$extra" -mindepth 1 -type d ! -path "$wg" -exec chmod 755 {} +

echo "OK: $extra is ready to copy onto /mnt"
