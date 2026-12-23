#!/usr/bin/env bash
# Builds the test plug-in's phone app, signed with a throwaway key. Usage: build.sh OUT.apk. Needs $ANDROID_HOME and a JDK.
set -euo pipefail
OUT=$(realpath "$1")
cd "$(dirname "$0")"
TOOLS=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)
JAR=$ANDROID_HOME/platforms/android-36/android.jar
DIR=$(mktemp -d)
trap 'rm -rf "$DIR"' EXIT

javac -nowarn --release 17 -cp "$JAR" -d "$DIR" MainActivity.java
"$TOOLS/d8" --min-api 30 --lib "$JAR" --output "$DIR" "$DIR"/run/otium/e2e/plugin/*.class
"$TOOLS/aapt2" link -I "$JAR" --manifest AndroidManifest.xml -o "$DIR/app.apk"
(cd "$DIR" && jar uf0 app.apk classes.dex)
"$TOOLS/zipalign" 4 "$DIR/app.apk" "$DIR/aligned.apk"
keytool -genkeypair -keystore "$DIR/key" -storepass throwaway -alias key -keyalg RSA -dname CN=test 2> /dev/null
"$TOOLS/apksigner" sign --ks "$DIR/key" --ks-pass pass:throwaway --out "$OUT" "$DIR/aligned.apk"
