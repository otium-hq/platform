#!/bin/sh
# Run by host/fdroid.nix as fdroid. Moves APKs dropped by CI into the repo, re-signs the index and uploads it all to S3.
set -eu
cd /srv/fdroid
new=""
for apk in inbox/*.apk; do
  [ -e "$apk" ] || continue
  mv "$apk" repo/
  new="$new repo/$(basename "$apk")"
done
failed=0
fdroid update --create-metadata || {
  # Reason: one APK fdroidserver can't read would otherwise block every later publish,
  # so the new arrivals are set aside, the repo is re-signed without them, and the run still fails
  failed=1
  mkdir -p rejected
  for apk in $new; do mv "$apk" rejected/; done
  fdroid update --create-metadata
}
# Reason: phones trust entry.jar, which names the index, which names the APKs. Uploading in reverse means
# whatever a phone reads first is already there; deletes come once nothing points at the files
s3cmd sync --exclude 'index*' --exclude 'entry*' repo/ s3://otium-fdroid/repo/
s3cmd sync --exclude 'entry.jar' repo/ s3://otium-fdroid/repo/
s3cmd sync --delete-removed --delete-after repo/ s3://otium-fdroid/repo/
exit $failed
