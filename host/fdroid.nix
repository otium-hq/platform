# F-Droid publishing on the tower: CI jobs drop APKs into /srv/fdroid/inbox, and a path unit starts publish.sh,
# which re-signs the index and uploads the repo to S3 for CloudFront. The script, config.yml, metadata/ and the
# key are backend-engineer-1's, restored from the backup; this file runs them.
{ pkgs, ... }:
let
  toolset = import ./toolset.nix pkgs;
in
{
  users.users.fdroid = { isSystemUser = true; group = "fdroid"; home = "/srv/fdroid"; };
  users.groups.fdroid = { };
  # Reason: the restore lands root-owned and 0700/0600 under the backup's umask. The publish user owns its state
  # and key; the script stays root's, so the service can't rewrite what it runs. The inbox is the runner's, with
  # the fdroid group so publish.sh can move APKs out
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
    "z /srv/fdroid/config.yml 0600 fdroid fdroid -"
    "z /srv/fdroid/keystore.p12 0600 fdroid fdroid -"
    "z /srv/fdroid/publish.sh 0755 root root -"
  ];
  systemd.paths.fdroid-publish = {
    wantedBy = [ "paths.target" ];
    pathConfig.PathExistsGlob = "/srv/fdroid/inbox/*.apk";
  };
  systemd.services.fdroid-publish = {
    # Reason: fdroidserver finds apksigner under ANDROID_HOME's build-tools, and apksigner needs java
    path = [ pkgs.fdroidserver pkgs.s3cmd pkgs.jdk21 ];
    environment = { inherit (toolset.env) ANDROID_HOME JAVA_HOME; };
    serviceConfig = {
      Type = "oneshot";
      User = "fdroid";
      Group = "fdroid";
      WorkingDirectory = "/srv/fdroid";
      # Reason: FDROID_KEYSTORE_PASS, FDROID_KEY_PASS and the bucket's AWS key, from the backup
      EnvironmentFile = "/etc/fdroid.env";
      ExecStart = "/srv/fdroid/publish.sh";
    };
  };
}
