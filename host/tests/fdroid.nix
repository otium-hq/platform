# F-Droid publishing in a VM: the key, tmp/ and /etc/fdroid.env come back from the backup root-owned and become
# fdroid's, config.yml and the icons come from host/fdroid/, and an APK a CI job drops in the inbox runs publish.sh
# as fdroid: it signs a new index with the repo's key and uploads in three syncs. S3 is out of reach, so s3cmd only
# logs. The key and its password are throwaway test values.
{ hostPkgs, ... }:
let
  # Reason: a real app from f-droid.org (8.6 KB), so fdroidserver parses and indexes it as it would a CI build
  apk = hostPkgs.fetchurl {
    url = "https://f-droid.org/repo/org.vi_server.red_screen_2.apk";
    sha256 = "5d1131f6c1b93c6bee9731d1b08d60b82e1162e809c2a8595981660a64a0cbbd";
  };
in
{
  name = "fdroid";
  # Reason: fdroid.nix takes ANDROID_HOME from toolset.nix, whose SDK needs the licence and unfree in this node's pkgs
  node.pkgsReadOnly = false;
  nodes.tower = { pkgs, lib, ... }: {
    imports = [ ../fdroid.nix ];
    nixpkgs.config = { allowUnfree = true; android_sdk.accept_license = true; };
    virtualisation.memorySize = 2048;
    users.users.gitlab-runner = { isSystemUser = true; group = "gitlab-runner"; };
    users.groups.gitlab-runner = { };
    systemd.services.fdroid-publish.path = lib.mkBefore [
      (pkgs.writeShellScriptBin "s3cmd" ''echo "$*" >> /srv/fdroid/tmp/s3cmd.log'')
    ];
    # Reason: the backup's files land root-owned before tmpfiles runs, as a restore leaves them; config.yml is the
    # restored copy that host/'s must replace
    system.activationScripts.restoreFdroid.text = ''
      install -d -m 755 /srv/fdroid/repo /srv/fdroid/metadata
      install -d -m 700 /srv/fdroid/tmp
      install -m 600 /dev/null /srv/fdroid/tmp/restored
      install -m 600 /dev/null /srv/fdroid/config.yml
      ${pkgs.jdk21}/bin/keytool -genkeypair -keystore /srv/fdroid/keystore.p12 -storetype PKCS12 -alias arketyped \
        -keyalg RSA -keysize 2048 -validity 365 -dname CN=test -storepass test-pass -keypass test-pass
      chmod 600 /srv/fdroid/keystore.p12
      printf '%s\n' FDROID_KEYSTORE_PASS=test-pass FDROID_KEY_PASS=test-pass > /etc/fdroid.env
      chmod 600 /etc/fdroid.env
    '';
  };
  testScript = ''
    tower.wait_for_unit("multi-user.target")

    with subtest("restored files become fdroid's; config.yml and the icons are host/'s"):
        for f, owner in [("repo", "fdroid 755"), ("metadata", "fdroid 755"), ("tmp", "fdroid 755"), ("keystore.p12", "fdroid 600"), ("config.yml", "fdroid 600"), ("inbox", "gitlab-runner 2775"), ("srclibs", "fdroid 755"), ("rejected", "fdroid 755"), ("tmp/restored", "fdroid 600")]:
            tower.succeed("stat -L -c '%U %a' /srv/fdroid/" + f + " | grep -qx '" + owner + "'")
        tower.succeed("cmp /srv/fdroid/config.yml ${../fdroid/config.yml}")
        tower.succeed("cmp /srv/fdroid/metadata/run.otium.launcher/en-US/icon.png ${../fdroid/metadata/run.otium.launcher/en-US/icon.png}")
        tower.succeed("cmp /srv/fdroid/metadata/hq.otium.pay.demo/en-US/icon.png ${../fdroid/metadata/hq.otium.pay.demo/en-US/icon.png}")

    with subtest("an APK a job drops in the inbox is published as fdroid: signed index, three syncs to the bucket"):
        tower.succeed("systemd-run --wait --quiet --uid=gitlab-runner --gid=gitlab-runner cp ${apk} /srv/fdroid/inbox/red.apk")
        tower.wait_until_succeeds("test \"$(wc -l < /srv/fdroid/tmp/s3cmd.log)\" = 3", timeout=300)
        tower.wait_until_succeeds("systemctl show -p ActiveState --value fdroid-publish | grep -qx inactive", timeout=30)
        tower.succeed("systemctl show -p Result --value fdroid-publish | grep -qx success")
        tower.succeed("test -f /srv/fdroid/repo/red.apk && test -z \"$(ls /srv/fdroid/inbox)\"")
        tower.succeed("test -f /srv/fdroid/repo/entry.jar && test -f /srv/fdroid/repo/index-v1.jar")
        tower.succeed("stat -c %U /srv/fdroid/metadata/org.vi_server.red_screen.yml | grep -qx fdroid")
        syncs = tower.succeed("cat /srv/fdroid/tmp/s3cmd.log").splitlines()
        assert all(s.startswith("sync ") and s.endswith(" repo/ s3://otium-fdroid/repo/") for s in syncs), syncs
        assert "--delete-removed" in syncs[2] and "--delete-removed" not in syncs[0] + syncs[1], syncs
  '';
}
