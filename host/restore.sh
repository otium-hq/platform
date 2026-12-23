#!/bin/sh
# Turns backup.sh's tower archive into the tree copied onto the new tower's /mnt before nixos-install,
# in the layout host/ reads. Never prints secrets.
# Usage: host/restore.sh <tower-<ts>.tar.gz> <fresh dir>, with TOWER_ROOT_PASSWORD set (host/template-secrets.env)
# and glab signed in to GitLab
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

# Reason: every repo's mirror job pushes to GitHub with the runner's key; its home moves to /var/lib, and
# runner.nix hands the files to the runner once the install has made it
mkdir -p "$extra/var/lib/gitlab-runner"
mv "$extra/home/gitlab-runner/.ssh" "$extra/home/gitlab-runner/.gitconfig" "$extra/var/lib/gitlab-runner/"
rm -r "${extra:?}/home"
chmod 700 "$extra/var/lib/gitlab-runner/.ssh"
chmod 600 "$extra/var/lib/gitlab-runner/.ssh/id_ed25519" "$extra/var/lib/gitlab-runner/.ssh/id_rsa"
chmod 644 "$extra/var/lib/gitlab-runner/.gitconfig"

# Reason: the tower's copy is 0777; the umask leaves it 0700, and a keystore needs no exec bit
chmod 600 "$extra/opt/arcnode/arcnode-ems-release.keystore"

# Reason: rom's signing keys get back the modes rom's keys job gave them; tar under the umask leaves the public
# halves 0600, and the dir stays out of the 755 below. runner.nix hands them to the runner
keys="$extra/srv/rom/keys"
chmod 700 "$keys"
find "$keys" -type f -name '*.pk8' -exec chmod 600 {} +
find "$keys" -type f ! -name '*.pk8' -exec chmod 644 {} +

# Reason: the runners' registrations stay in the archive; the NixOS runner writes its own config.toml
rm -r "${extra:?}/etc/gitlab-runner"

# Reason: /etc/environment is the runner's EnvironmentFile (runner.nix), every job's passwords as on Debian.
# Debian's paths would override the toolset's, since an EnvironmentFile beats the unit's own environment
env="$extra/etc/environment"
grep -v -E '^(PATH|JAVA_HOME|ANDROID_HOME|ANDROID_SDK_ROOT)=' "$env" > "$env.new"
mv "$env.new" "$env"

# Reason: the owner set these in GitLab by hand, never on the tower; the one file gets them too. GitLab's copies
# stay and still win in jobs. Values are plain base64 and URL characters, so systemd reads the raw line as is
for v in groups/otium-hq:OTIUM_RELEASE_KEYSTORE_B64 groups/otium-hq:OTIUM_RELEASE_KEYSTORE_PASSWORD \
  groups/otium-hq:FDROID_REPO_URL groups/arcnode-io:AWS_DEFAULT_REGION projects/arcnode-io%2Fdlr-rtu-firmware:PI_PYTHON; do
  var=$(glab api "${v%%:*}/variables/${v#*:}")
  printf '%s' "$var" | jq -r '"\(.key)=\(.value)"' >> "$env"
done

# Reason: tar makes the parents (etc, srv, opt) under umask 077, and the copy onto /mnt would carry 0700 onto the
# new root's /etc; the secrets stay guarded by their own 0600 and their dirs' 0700
find "$extra" -mindepth 1 -type d ! -path "$wg" ! -path "$extra/var/lib/gitlab-runner/.ssh" ! -path "$keys" -exec chmod 755 {} +

echo "OK: $extra is ready to copy onto /mnt"
