#!/bin/sh
# Pulls what must survive the tower's wipe onto this machine, as two archives. Never prints secrets.
#   tower-<ts>.tar.gz: what the new tower restores (restore.sh), with the runner's GitHub mirror key and git
#     identity, every runner's registration in config.toml, all of /srv/fdroid (key, config, repo), and rom's
#     signing keys, which can never be remade once a phone trusts them, and rom's first signed FP6 build (3 h to
#     remake). SSH host keys and Tailscale aren't kept.
#   work-<ts>.tar.gz: work that exists only on the tower, kept on this machine; nothing restores it.
# Usage: host/backup.sh <dest dir>   (restore: host/wipe.md)
set -eu

TOWER=admin@173.211.12.43
TOWER_PORT=8922
TOWER_KEY=~/sb-mac.pem
# Reason: relative to /, so the archive unpacks straight into the tree copied onto the new tower's /mnt
KEEP="etc/wireguard
srv/fdroid
etc/fdroid.env
etc/environment
opt/arcnode/arcnode-ems-release.keystore
home/gitlab-runner/.ssh
home/gitlab-runner/.gitconfig
etc/gitlab-runner/config.toml
srv/rom/keys
srv/rom/zips/FP6"
# What the tower-side script below writes into work-<ts>.tar.gz
WORK="opt/content-creation/transcribe.py
usr/local/bin/gpu-watch.py
home/admin/.zshrc
home/gitlab-runner/.zshrc
etc/systemd/system/fdroid-publish.service
etc/systemd/system/fdroid-publish.path
etc/caddy/sites/fdroid.caddy
srv/backups
qwen.untracked.tar
probe-pr.HEAD
probe-pr.diff
probe-pr.untracked.tar
agent.HEAD
agent.diff
analyst-api.HEAD
analyst-api.bundle
analyst-api.diff"

dest=$1
umask 077
mkdir -p "$dest"
ts=$(date +%Y%m%d-%H%M%S)

tower() { ssh -o BatchMode=yes -i "$TOWER_KEY" -p "$TOWER_PORT" "$TOWER" "$@"; }

# $1 archive, $2 newline list of paths it must hold
check() {
  listing=$(tar -tzf "$1")
  for p in $2; do
    echo "$listing" | grep -qx -e "$p" -e "$p/" -e "./$p" || { echo "FAIL: $p missing from $1"; exit 1; }
  done
  (cd "$dest" && sha256sum "$(basename "$1")" > "$(basename "$1").sha256")
  echo "OK: $(echo "$2" | wc -l) paths in $1 ($(du -h "$1" | cut -f1))"
}

out="$dest/tower-$ts.tar.gz"
# Reason: one line for the remote shell, where a newline would end the tar command
tower "sudo tar -C / -czf - $(echo "$KEEP" | tr '\n' ' ')" > "$out"
check "$out" "$KEEP"

out="$dest/work-$ts.tar.gz"
# Reason: git diffs and a bundle of unpushed commits instead of whole checkouts (GBs of venvs and weights);
# each .HEAD names the commit its diff applies to
tower 'sudo sh -s' > "$out" <<'TOWER'
set -eu
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
# Reason: git as the repo's owner; as root, a diff rewrites .git/index owned by root and the owner's next
# git (a CI job) can't touch it. Outputs go to stdout, since the owner can't write into root's $t
g() { d=$1; shift; runuser -u "$(stat -c %U "$d")" -- git -C "$d" "$@"; }
untracked() { g "$1" ls-files -z --others --exclude-standard | tar -C "$1" --null -T - -cf "$2"; }
untracked /home/admin/qwen "$t/qwen.untracked.tar"
g /home/admin/probe/pr rev-parse HEAD > "$t/probe-pr.HEAD"
g /home/admin/probe/pr diff --binary HEAD > "$t/probe-pr.diff"
untracked /home/admin/probe/pr "$t/probe-pr.untracked.tar"
g /home/gitlab-runner/agent rev-parse HEAD > "$t/agent.HEAD"
g /home/gitlab-runner/agent diff --binary HEAD > "$t/agent.diff"
g /home/gitlab-runner/analyst-api rev-parse HEAD > "$t/analyst-api.HEAD"
g /home/gitlab-runner/analyst-api bundle create -q - --branches --not --remotes > "$t/analyst-api.bundle"
g /home/gitlab-runner/analyst-api diff --binary HEAD > "$t/analyst-api.diff"
tar -czf - -C / opt/content-creation/transcribe.py usr/local/bin/gpu-watch.py home/admin/.zshrc home/gitlab-runner/.zshrc \
  etc/systemd/system/fdroid-publish.service etc/systemd/system/fdroid-publish.path etc/caddy/sites/fdroid.caddy \
  srv/backups -C "$t" .
TOWER
check "$out" "$WORK"
