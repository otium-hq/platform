# Rehearsal only, sourced on the laptop (sh or zsh): rehearsal.invalid becomes the rehearsal VM (nixvm's
# 127.0.0.1:18922, through the tower and nixvm), the real tower's address is refused, glab answers without
# reaching GitLab, and HOME is a scratch dir, so the runbook's ~/otium-backups and ~/tower-tree land there.
REH=$(mktemp -d)
REH_KEY=$HOME/sb-mac.pem
mkdir -p "$REH/bin" "$REH/home"
ln -s "$REH_KEY" "$REH/home/sb-mac.pem"
echo '[127.0.0.1]:2222 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEFqBqKi5NmDX9YgI+rLrUFaPDEcpx2rT4fwI5OjBzUl' > "$REH/nixvm_known_hosts"
cat > "$REH/hop" <<HOP
#!/bin/sh
exec /usr/bin/ssh -F none -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=yes \\
  -o UserKnownHostsFile=$REH/nixvm_known_hosts -i $REH_KEY \\
  -o ProxyCommand="/usr/bin/ssh -F none -o BatchMode=yes -o StrictHostKeyChecking=yes -i $REH_KEY -p 8922 -W %h:%p admin@173.211.12.43" \\
  -p 2222 root@127.0.0.1 -W 127.0.0.1:18922
HOP
cat > "$REH/ssh_config" <<CFG
Host 173.211.12.43
  ProxyCommand false
Host rehearsal.invalid
  ProxyCommand $REH/hop
  UserKnownHostsFile $REH/known_hosts
  StrictHostKeyChecking accept-new
  IdentitiesOnly yes
  ServerAliveInterval 15
  LogLevel ERROR
CFG
printf '#!/bin/sh\nexec /usr/bin/ssh -F %s/ssh_config "$@"\n' "$REH" > "$REH/bin/ssh"
printf '#!/bin/sh\ncase " $* " in *" -R "*) exec /usr/bin/ssh-keygen -f %s/known_hosts "$@";; esac\nexec /usr/bin/ssh-keygen "$@"\n' "$REH" > "$REH/bin/ssh-keygen"
cat > "$REH/bin/glab" <<'GLAB'
#!/bin/sh
echo "glab $*" >> "$(dirname "$0")/../glab.log"
case "$*" in
  *pipeline_schedules/*active=false*) echo '{"active":false}' ;;
  *pipeline_schedules/*active=true*) echo '{"active":true}' ;;
  *runners/*paused=true*) echo '{"paused":true}' ;;
  *runners/*paused=false*) echo '{"paused":false}' ;;
  *variables/*) k=$2; [ "$1" = api ] || k=$1; printf '{"key":"%s","value":"rehearsal-dummy"}\n' "${k##*/}" ;;
  *) echo "glab stub: unexpected call: $*" >&2; exit 1 ;;
esac
GLAB
chmod +x "$REH/hop" "$REH/bin/"*
export PATH="$REH/bin:$PATH" HOME="$REH/home" TOWER_ROOT_PASSWORD=rehearsal-dummy
echo "rehearsal env in $REH (glab calls: $REH/glab.log)"
