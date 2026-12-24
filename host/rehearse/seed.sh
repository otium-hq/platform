# Rehearsal only, as root on the rehearsal VM's Debian: the tower's keep-list and work paths, with dummy contents,
# so backup.sh and restore.sh run unchanged. Every value here is a throwaway.
set -eu
DEBIAN_FRONTEND=noninteractive apt-get install -y -q git > /dev/null
id gitlab-runner > /dev/null 2>&1 || useradd -m -s /bin/bash gitlab-runner
echo rehearsal > /etc/rehearsal-marker

# keep list
echo unused > /etc/wireguard/privatekey
echo unused > /etc/wireguard/publickey
mkdir -p /srv/fdroid/repo /srv/fdroid/metadata
printf '#!/bin/sh\necho "rehearsal publish.sh: no S3 here"\n' > /srv/fdroid/publish.sh
chmod 777 /srv/fdroid/publish.sh
echo 'repo_url: https://example.invalid/repo' > /srv/fdroid/config.yml
echo dummy > /srv/fdroid/keystore.p12
printf 'FDROID_KEYSTORE_PASS=dummy\nFDROID_KEY_PASS=dummy\n' > /etc/fdroid.env
printf 'PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"\nJAVA_HOME=/usr/lib/jvm/x\nANDROID_HOME=/opt/sdk\nANDROID_SDK_ROOT=/opt/sdk\nHARBOR_PASSWORD="dummy"\n' > /etc/environment
mkdir -p /opt/arcnode
echo dummy > /opt/arcnode/arcnode-ems-release.keystore
chmod 777 /opt/arcnode/arcnode-ems-release.keystore
install -d -o gitlab-runner -g gitlab-runner -m 700 /home/gitlab-runner/.ssh
for f in id_ed25519 id_rsa; do echo dummy > /home/gitlab-runner/.ssh/$f; echo dummy-pub > /home/gitlab-runner/.ssh/$f.pub; done
echo 'github.com ssh-ed25519 AAAAdummy' > /home/gitlab-runner/.ssh/known_hosts
printf '[user]\n\tname = rehearsal\n\temail = rehearsal@example.invalid\n' > /home/gitlab-runner/.gitconfig
chown -R gitlab-runner:gitlab-runner /home/gitlab-runner
mkdir -p /etc/gitlab-runner
{
  echo 'concurrent = 1'
  for r in fsenergy:46119506 agent-framework:49360397 engineering-with-ai:52215890 arcnode:52646270 otium:54774255 otium-hq:55886176; do
    printf '\n[[runners]]\n  name = "%s"\n  url = "https://gitlab.com"\n  id = %s\n  token = "glrt-rehearsal-%s"\n  executor = "shell"\n' "${r%%:*}" "${r#*:}" "${r%%:*}"
  done
} > /etc/gitlab-runner/config.toml
mkdir -p /srv/rom/keys
echo 'PRODUCT_DEFAULT_DEV_CERTIFICATE := dummy' > /srv/rom/keys/keys.mk
for k in platform shared media; do echo dummy > /srv/rom/keys/$k.pk8; echo dummy > /srv/rom/keys/$k.x509.pem; done
# Reason: rom's FP6 build as on the tower: root's, 0644 but for one image at 0600
mkdir -p /srv/rom/zips/FP6
for f in FP6.zip FP6.zip.sha256sum FP6-boot.img; do echo dummy > /srv/rom/zips/FP6/lineage-24.0-20261201-UNOFFICIAL-$f; done
install -m 600 /dev/null /srv/rom/zips/FP6/lineage-24.0-20261201-UNOFFICIAL-FP6-super_empty.img

# work list
mkdir -p /opt/content-creation /etc/caddy/sites /srv/backups
echo '# dummy' > /opt/content-creation/transcribe.py
echo '# dummy' > /usr/local/bin/gpu-watch.py
echo '# dummy' > /home/admin/.zshrc
echo '# dummy' > /home/gitlab-runner/.zshrc
printf '[Unit]\nDescription=dummy\n' > /etc/systemd/system/fdroid-publish.service
printf '[Unit]\nDescription=dummy\n' > /etc/systemd/system/fdroid-publish.path
echo '# dummy' > /etc/caddy/sites/fdroid.caddy
echo dummy > /srv/backups/dummy
for d in var/lib/neo4j/data home/dev/claude-arcnode-docs srv/otium/assets/avatars root/quarantine/postmaster data/minio \
  srv/comfyui/storage/ComfyUI/output srv/comfyui/storage/ComfyUI/user; do mkdir -p /$d; echo dummy > /$d/dummy; done
mkdir -p /var/spool/cron/crontabs && echo '# dummy' > /var/spool/cron/crontabs/root
# Reason: the host's own databases. PostgreSQL is Debian's, with one database of ours, so backup.sh checks a real
# pg_dumpall; MongoDB isn't in Debian, so its two tools are stand-ins that list and dump one database
DEBIAN_FRONTEND=noninteractive apt-get install -y -q postgresql > /dev/null
runuser -u postgres -- createdb rehearsal
printf '#!/bin/sh\nprintf "admin\\nconfig\\nlocal\\nrehearsal\\n"\n' > /usr/local/bin/mongosh
cat > /usr/local/bin/mongodump <<'MONGO'
#!/bin/sh
for a; do case $a in --out=*) d=${a#--out=};; esac; done
mkdir -p "$d/admin" "$d/rehearsal" && echo dummy > "$d/admin/system.version.bson" && echo dummy > "$d/rehearsal/c.bson"
MONGO
chmod 755 /usr/local/bin/mongosh /usr/local/bin/mongodump
as() { runuser -u "$1" -- env HOME="/home/$1" GIT_AUTHOR_NAME=r GIT_AUTHOR_EMAIL=r@example.invalid GIT_COMMITTER_NAME=r GIT_COMMITTER_EMAIL=r@example.invalid sh -c "$2"; }
as admin 'mkdir -p ~/qwen && cd ~/qwen && git init -q && git commit -q --allow-empty -m init && echo u > untracked.txt'
as admin 'mkdir -p ~/probe/pr && cd ~/probe/pr && git init -q && echo a > a && git add a && git commit -q -m a && echo b >> a && echo u > new.txt'
as gitlab-runner 'mkdir -p ~/agent && cd ~/agent && git init -q && echo a > a && git add a && git commit -q -m a && echo b >> a'
as gitlab-runner 'git init -q --bare ~/origin.git && mkdir -p ~/analyst-api && cd ~/analyst-api && git init -q && echo a > a && git add a && git commit -q -m a && git remote add origin ~/origin.git && git push -q origin HEAD:refs/heads/main && git fetch -q origin && echo b >> a && git commit -q -am b && echo c >> a'

# today's runner process, with no job under it
cp /usr/bin/sleep /usr/local/bin/gitlab-runner
setsid /usr/local/bin/gitlab-runner infinity > /dev/null 2>&1 < /dev/null &
sleep 1
pgrep -x gitlab-runner > /dev/null
echo "seeded: $(find /etc/wireguard /srv /etc/fdroid.env /etc/environment /opt/arcnode /home/gitlab-runner/.ssh /etc/gitlab-runner -type f | wc -l) keep files"
