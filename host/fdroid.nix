# F-Droid publishing on the tower: CI jobs drop APKs into /srv/fdroid/inbox, and a path unit starts publish.sh,
# which re-signs the index and uploads the repo to S3 for CloudFront; a failed run is tried again, and every boot
# publishes once. The script, config.yml, the icons and the GitHub apps' metadata are in fdroid/; the key, the repo's
# APKs and /etc/fdroid.env come back from the backup.
{ pkgs, ... }:
let
  toolset = import ./toolset.nix pkgs;
in
{
  users.users.fdroid = { isSystemUser = true; group = "fdroid"; home = "/srv/fdroid"; };
  users.groups.fdroid = { };
  # Reason: fdroidserver warns unless config.yml is 0600 and its owner's, so a copy in /etc, not a store link
  environment.etc."fdroid/config.yml" = {
    source = ./fdroid/config.yml;
    mode = "0600";
    user = "fdroid";
    group = "fdroid";
  };
  # Reason: the restore lands root-owned and 0700/0600 under the backup's umask. The publish user owns its state
  # and key; the script runs from the store, so the service can't rewrite what it runs. The inbox is the
  # runner's, with the fdroid group so publish.sh can move APKs out
  systemd.tmpfiles.rules = [
    "d /srv/fdroid/inbox 2775 gitlab-runner fdroid -"
    "Z /srv/fdroid/repo - fdroid fdroid -"
    "Z /srv/fdroid/metadata - fdroid fdroid -"
    # Reason: fdroidserver makes srclibs/ at startup and fails if it can't, so these exist even without a restore
    "d /srv/fdroid/srclibs 0755 fdroid fdroid -"
    "d /srv/fdroid/tmp 0755 fdroid fdroid -"
    "d /srv/fdroid/rejected 0755 fdroid fdroid -"
    # Reason: the restore brings fdroidserver's caches in tmp/ root-owned, and every publish rewrites them
    "Z /srv/fdroid/tmp - fdroid fdroid -"
    "L+ /srv/fdroid/config.yml - - - - /etc/fdroid/config.yml"
    # Reason: fdroidserver's legacy icon buckets cap at 192px, so these apps carry a 512px icon in metadata/. The
    # folders are fdroid's like metadata/ itself: tmpfiles won't make root's folders inside a user's
    "d /srv/fdroid/metadata/run.otium.launcher 0755 fdroid fdroid -"
    "d /srv/fdroid/metadata/run.otium.launcher/en-US 0755 fdroid fdroid -"
    "d /srv/fdroid/metadata/hq.otium.pay.demo 0755 fdroid fdroid -"
    "d /srv/fdroid/metadata/hq.otium.pay.demo/en-US 0755 fdroid fdroid -"
    "d /srv/fdroid/metadata/org.askanen.kromite 0755 fdroid fdroid -"
    "d /srv/fdroid/metadata/org.askanen.kromite/en-US 0755 fdroid fdroid -"
    "d /srv/fdroid/metadata/com.x8bit.bitwarden 0755 fdroid fdroid -"
    "d /srv/fdroid/metadata/com.x8bit.bitwarden/en-US 0755 fdroid fdroid -"
    "L+ /srv/fdroid/metadata/run.otium.launcher/en-US/icon.png - - - - ${./fdroid/metadata/run.otium.launcher/en-US/icon.png}"
    "L+ /srv/fdroid/metadata/hq.otium.pay.demo/en-US/icon.png - - - - ${./fdroid/metadata/hq.otium.pay.demo/en-US/icon.png}"
    "L+ /srv/fdroid/metadata/org.askanen.kromite/en-US/icon.png - - - - ${./fdroid/metadata/org.askanen.kromite/en-US/icon.png}"
    "L+ /srv/fdroid/metadata/com.x8bit.bitwarden/en-US/icon.png - - - - ${./fdroid/metadata/com.x8bit.bitwarden/en-US/icon.png}"
    # Reason: the GPL apps we take from GitHub carry their licence and source address. fdroidserver writes a metadata
    # file only for an app that has none, so host/'s stays as it is
    "L+ /srv/fdroid/metadata/org.askanen.kromite.yml - - - - ${./fdroid/metadata/org.askanen.kromite.yml}"
    "L+ /srv/fdroid/metadata/com.x8bit.bitwarden.yml - - - - ${./fdroid/metadata/com.x8bit.bitwarden.yml}"
    "z /srv/fdroid/keystore.p12 0600 fdroid fdroid -"
  ];
  systemd.paths.fdroid-publish = {
    wantedBy = [ "paths.target" ];
    pathConfig.PathExistsGlob = "/srv/fdroid/inbox/*.apk";
  };
  systemd.services.fdroid-publish = {
    # Reason: fdroidserver finds apksigner under ANDROID_HOME's build-tools, and apksigner needs java
    path = [ pkgs.fdroidserver pkgs.s3cmd pkgs.jdk21 pkgs.jq ];
    environment = { inherit (toolset.env) ANDROID_HOME JAVA_HOME; };
    serviceConfig = {
      Type = "oneshot";
      User = "fdroid";
      Group = "fdroid";
      WorkingDirectory = "/srv/fdroid";
      # Reason: FDROID_KEYSTORE_PASS, FDROID_KEY_PASS and the bucket's AWS key, from the backup
      EnvironmentFile = "/etc/fdroid.env";
      ExecStart = "${pkgs.runtimeShell} ${./fdroid/publish.sh}";
      # Reason: an upload cut short can leave a new index under the old entry.jar, and phones then refuse the whole
      # store, so a failed run is tried again until one goes through
      Restart = "on-failure";
      RestartSec = "5min";
    };
  };
  # Reason: a run cut short by the tower restarting isn't tried again, so every boot publishes once
  systemd.timers.fdroid-publish = {
    wantedBy = [ "timers.target" ];
    timerConfig.OnBootSec = "2min";
  };
}
