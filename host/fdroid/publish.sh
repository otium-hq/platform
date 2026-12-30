#!/bin/sh
# Run by host/fdroid.nix as fdroid. Moves APKs dropped by CI into the repo, re-signs the index and uploads it all to S3.
# An APK the index leaves out, or one below the versionCode its app had, goes to rejected/ and the APK it replaced
# stays; the job that dropped it sees that in the public index. A failed run exits non-zero and systemd retries it.
set -eu
cd /srv/fdroid
# "package versionCode" of the APK the index lists as file $1 with sha256 $2
indexed() {
  jq -r --arg f "/$1" --arg h "$2" '.packages | to_entries[] | .key as $p | .value.versions[]
    | select(.file.name == $f and .file.sha256 == $h) | "\($p) \(.manifest.versionCode)"' repo/index-v2.json
}
# The highest versionCode package $1 had before this run
had() { jq --arg p "$1" '[.packages[$p].versions[]?.manifest.versionCode] | max // 0' tmp/index-before.json; }

# Reason: a new APK takes its predecessor's file name, so until its check is done tmp/replaced holds the
# predecessor, or an empty file if it had none, and tmp/index-before.json the index from before. A run cut short
# leaves both, and the next run checks those APKs
mkdir -p tmp/replaced
[ -e tmp/index-before.json ] || cp repo/index-v2.json tmp/index-before.json 2> /dev/null ||
  echo '{"packages": {}}' > tmp/index-before.json
for apk in inbox/*.apk; do
  [ -e "$apk" ] || continue
  name=$(basename "$apk")
  # Reason: a predecessor already waiting is the one phones have, so it stays
  if [ ! -e "tmp/replaced/$name" ]; then
    if [ -e "repo/$name" ]; then mv "repo/$name" tmp/replaced/; else : > "tmp/replaced/$name"; fi
  fi
  mv "$apk" repo/
done
updated=true
fdroid update --create-metadata || updated=false
refused=false
for waiting in tmp/replaced/*; do
  [ -e "$waiting" ] || continue
  name=${waiting#tmp/replaced/}
  entry=""
  if [ -e "repo/$name" ]; then
    entry=$(indexed "$name" "$(sha256sum "repo/$name" | cut -d ' ' -f 1)" 2> /dev/null) || entry=""
  fi
  before=0
  [ -z "$entry" ] || before=$(had "${entry% *}")
  # Reason: an APK fdroidserver failed on or skipped would take its app out of the store, and Android won't update
  # to a lower versionCode, such as an older pipeline's
  if [ -z "$entry" ] || [ "${entry#* }" -lt "$before" ]; then
    echo "refused: $name, ${entry:-left out of the index}${entry:+ is below versionCode $before}" >&2
    [ ! -e "repo/$name" ] || mv "repo/$name" rejected/
    [ ! -s "$waiting" ] || mv "$waiting" repo/
    refused=true
  fi
done
# Reason: the second update leaves the refused APKs out, and after a failed first one it's the retry that must work
if ! $updated || $refused; then fdroid update --create-metadata; fi
rm -f tmp/replaced/* tmp/index-before.json
# Reason: phones trust entry.jar, which names the index, which names the APKs. Uploading in reverse means
# whatever a phone reads first is already there; deletes come once nothing points at the files
s3cmd sync --exclude 'index*' --exclude 'entry*' repo/ s3://otium-fdroid/repo/
s3cmd sync --exclude 'entry.jar' repo/ s3://otium-fdroid/repo/
s3cmd sync --delete-removed --delete-after repo/ s3://otium-fdroid/repo/
