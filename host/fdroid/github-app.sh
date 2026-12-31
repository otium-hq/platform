#!/usr/bin/env bash
# Takes Kromite's newest GitHub release into our F-Droid store (kromite.md): platform's CI runs it hourly on the
# tower as gitlab-runner. usage: kromite.sh [--check]   --check does every check and stops before the inbox.
# Exit 0: the public store lists it, or nothing new. Exit 1: refused, or not in the public store in time.
set -euo pipefail
umask 022
API=${KROMITE_API:-https://api.github.com/repos/askanen/kromite/releases/latest}
PACKAGE=${KROMITE_PACKAGE:-org.askanen.kromite}
# SHA-256 of askanen's signing certificate, the same in every release we compared
SIGNER=${KROMITE_SIGNER:-2fdb406b171cc5e86271e0c46cdf233d7fd60f11240017cf78aaa9ea4e0c0af6}
STORE=${FDROID_DIR:-/srv/fdroid}
# What phones see: the store's public index
INDEX=${FDROID_REPO_URL:-https://fdroid.otium.run/repo}/index-v2.json
# Seconds publish.sh gets to put a new APK in the public index; its upload takes about 75 s
WAIT=${KROMITE_WAIT:-600}
# The last tag the public store listed, and the downloads while they're checked
STATE=${KROMITE_STATE:-$HOME/.local/state/kromite}
TOOLS=$ANDROID_HOME/build-tools/36.0.0
ASSET=arm64_ChromePublic.apk
check=false
[[ ${1:-} == --check ]] && check=true

refuse() { echo "refused: $*" >&2; exit 1; }
# The first line of aapt2's badging: package: name='…' versionCode='…' …
badging() { local out; out=$("$TOOLS/aapt2" dump badging "$1"); head -n 1 <<< "$out"; }
field() { sed -n "s/.* $1='\([^']*\)'.*/\1/p" <<< "$2"; }
# The versionCodes the public index lists for the package, one a line
published() { curl -fsSL "$INDEX" | jq -r --arg p "$PACKAGE" '.packages[$p].versions[]?.manifest.versionCode'; }

release=$(curl -fsSL "$API")
tag=$(jq -er .tag_name <<< "$release")
# Reason: the tag spares an hourly 369 MB download; the versionCode below is what decides
if [[ $(cat "$STATE/tag" 2> /dev/null) == "$tag" ]]; then
  echo "$tag: already taken"
  exit 0
fi
url() { jq -er --arg name "$1" '.assets[] | select(.name == $name) | .browser_download_url' <<< "$release"; }
mkdir -p "$STATE"
work=$(mktemp -d "$STATE/work.XXXXXX")
trap 'rm -rf "$work"' EXIT
curl -fsSL -o "$work/$ASSET" "$(url "$ASSET")"
curl -fsSL -o "$work/SHA256SUMS" "$(url SHA256SUMS)"

want=$(awk -v name="$ASSET" '$2 == name || $2 == "*" name { print $1 }' "$work/SHA256SUMS")
got=$(sha256sum "$work/$ASSET" | cut -d ' ' -f 1)
[[ -n $want && $got == "$want" ]] || refuse "$tag: sha256 $got, SHA256SUMS says ${want:-nothing}"
certs=$("$TOOLS/apksigner" verify --print-certs "$work/$ASSET") || refuse "$tag: the signature doesn't verify"
# Reason: every signer must be the pinned one; a second signer could sign updates just as well
signers=$(sed -n 's/^Signer #[0-9]* certificate SHA-256 digest: //p' <<< "$certs" | sort -u)
[[ $signers == "$SIGNER" ]] || refuse "$tag: signer ${signers:-none}, pinned $SIGNER"

apk=$(badging "$work/$ASSET")
[[ $(field name "$apk") == "$PACKAGE" ]] || refuse "$tag: package $(field name "$apk"), not $PACKAGE"
code=$(field versionCode "$apk")
[[ $code =~ ^[0-9]+$ ]] || refuse "$tag: no versionCode in its manifest"
have=$(published | sort -n | tail -n 1)
have=${have:--1}
# Reason: Android doesn't update to a lower versionCode, and a lower one from upstream needs a person's look
(( code >= have )) || refuse "$tag: versionCode $code is lower than the store's $have"
if (( code == have )); then
  echo "$tag: versionCode $code is already in the store"
  $check || echo "$tag" > "$STATE/tag"
  exit 0
fi
echo "$tag: $PACKAGE versionCode $code, sha256 $got, signer $signers"
! $check || exit 0
# Reason: publish starts on inbox/*.apk, so the APK arrives under a name it ignores and is renamed once it's whole
mv "$work/$ASSET" "$STORE/inbox/.$PACKAGE.apk.part"
mv "$STORE/inbox/.$PACKAGE.apk.part" "$STORE/inbox/$PACKAGE.apk"
# Reason: the tag is kept only once phones can see the APK. A failed upload or an APK publish.sh refused leaves it
# unkept, so this run goes red and the next hour tries again
for ((waited = 0; waited < WAIT; waited += 5)); do
  if grep -qx "$code" <<< "$(published)"; then
    echo "$tag: the public store lists versionCode $code"
    echo "$tag" > "$STATE/tag"
    exit 0
  fi
  sleep 5
done
refuse "$tag: the public store doesn't list versionCode $code after ${WAIT}s; see journalctl -u fdroid-publish"
