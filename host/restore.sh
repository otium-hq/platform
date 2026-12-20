#!/bin/sh
# Turns a backup.sh archive into the tree nixos-anywhere copies onto the new tower (--extra-files),
# in the layout host/ reads. Never prints secrets.
# Usage: host/restore.sh <archive.tar.gz> <extra-files dir>
set -eu

archive=$1
extra=$2
umask 077
(cd "$(dirname "$archive")" && sha256sum -c --quiet "$(basename "$archive").sha256")
[ ! -e "$extra" ] || { echo "FAIL: $extra exists; give a fresh dir"; exit 1; }
mkdir -p "$extra"
tar -C "$extra" -xzf "$archive"

# Reason: the live key sits inline in wg-quick's wg0.conf (the old privatekey file holds a different key);
# host/ declares wg0 in Nix and reads only the key, from wg0.key
wg="$extra/etc/wireguard"
sed -n 's/^PrivateKey *= *//p' "$wg/wg0.conf" > "$wg/wg0.key"
[ -s "$wg/wg0.key" ] || { echo "FAIL: no PrivateKey in wg0.conf"; exit 1; }
rm "$wg/wg0.conf" "$wg/privatekey" "$wg/publickey"

# Reason: NixOS' gitlab-runner module registers each runner from an env file with CI_SERVER_URL and
# CI_SERVER_TOKEN; a glrt- token re-attaches the same runner, so its jobs and settings on GitLab carry over
python3 -I - "$extra/etc/gitlab-runner/config.toml" <<'EOF'
import pathlib, sys, tomllib

config = pathlib.Path(sys.argv[1])
for runner in tomllib.loads(config.read_text())["runners"]:
    env = config.parent / f"{runner['name']}.env"
    env.write_text(f"CI_SERVER_URL={runner['url']}\nCI_SERVER_TOKEN={runner['token']}\n")
    print(f"runner: {runner['name']}")
config.unlink()
EOF

# Reason: NixOS writes its own /etc/environment; Debian's held arcnode's release-key values (and other projects'
# secrets, which stay in the archive only)
grep '^ANDROID_RELEASE_' "$extra/etc/environment" > "$extra/etc/arcnode-release.env"
[ "$(wc -l < "$extra/etc/arcnode-release.env")" -eq 4 ] || { echo "FAIL: want 4 ANDROID_RELEASE_ values"; exit 1; }
rm "$extra/etc/environment"

echo "OK: $extra is ready for nixos-anywhere --extra-files"
