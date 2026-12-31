# F-Droid publishing in a VM: the key, tmp/ and /etc/fdroid.env come back from the backup root-owned and become
# fdroid's, config.yml, the icons and the GitHub apps' metadata come from host/fdroid/, the store is published once
# after boot (which reads that metadata), and an APK a CI job drops in the inbox runs publish.sh as fdroid: it signs a
# new index with the repo's key and uploads in three syncs. An APK the index can't take, or an older build, leaves the
# published one in place, also when the run that took it was cut short; a failed upload is tried again. S3 is out of
# reach, so s3cmd only logs. The key and its password are throwaway test values.
{ hostPkgs, ... }:
let
  # Reason: a real app from f-droid.org (8.6 KB), so fdroidserver parses and indexes it as it would a CI build
  apk = hostPkgs.fetchurl {
    url = "https://f-droid.org/repo/org.vi_server.red_screen_2.apk";
    sha256 = "5d1131f6c1b93c6bee9731d1b08d60b82e1162e809c2a8595981660a64a0cbbd";
  };
  # The same app and signer, one versionCode lower
  older = hostPkgs.fetchurl {
    url = "https://f-droid.org/repo/org.vi_server.red_screen_1.apk";
    sha256 = "02386bb83983d8ca8a1e9d7972f169d9ec4723fd99758a93c6aeb587f4537006";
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
    environment.systemPackages = [ pkgs.jq ];
    # Reason: logs each sync instead, and fails it while tmp/s3-down exists, as an upload that can't reach S3.
    # fdroid runs the real one, and while tmp/cut exists kills publish.sh after it, as a run cut short before its checks
    systemd.services.fdroid-publish.path = lib.mkBefore [
      (pkgs.writeShellScriptBin "fdroid" ''
        ${pkgs.fdroidserver}/bin/fdroid "$@"
        status=$?
        if [ -e /srv/fdroid/tmp/cut ]; then rm /srv/fdroid/tmp/cut; kill -9 $PPID; fi
        exit $status
      '')
      (pkgs.writeShellScriptBin "s3cmd" ''
        log=/srv/fdroid/tmp/s3cmd.log
        if [ -e /srv/fdroid/tmp/s3-down ]; then echo "down $*" >> $log; exit 1; fi
        echo "$*" >> $log
      '')
    ];
    # Reason: the tower waits minutes between tries; the test, a second
    systemd.services.fdroid-publish.serviceConfig.RestartSec = lib.mkForce "1s";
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

    with subtest("restored files become fdroid's; config.yml, the icons and the GitHub apps' metadata are host/'s"):
        for f, owner in [("repo", "fdroid 755"), ("metadata", "fdroid 755"), ("tmp", "fdroid 755"), ("keystore.p12", "fdroid 600"), ("config.yml", "fdroid 600"), ("inbox", "gitlab-runner 2775"), ("srclibs", "fdroid 755"), ("rejected", "fdroid 755"), ("tmp/restored", "fdroid 600")]:
            tower.succeed("stat -L -c '%U %a' /srv/fdroid/" + f + " | grep -qx '" + owner + "'")
        tower.succeed("cmp /srv/fdroid/config.yml ${../fdroid/config.yml}")
        for f in ["run.otium.launcher/en-US/icon.png", "hq.otium.pay.demo/en-US/icon.png", "org.askanen.kromite/en-US/icon.png",
                  "com.x8bit.bitwarden/en-US/icon.png", "run.otium.mercury/en-US/icon.png", "run.otium.setup/en-US/icon.png",
                  "org.askanen.kromite.yml", "com.x8bit.bitwarden.yml"]:
            tower.succeed(f"cmp /srv/fdroid/metadata/{f} ${../fdroid/metadata}/{f}")

    LOG = "/srv/fdroid/tmp/s3cmd.log"

    def uploads():
        """The syncs that reached the bucket, oldest first."""
        return [s for s in tower.succeed(f"cat {LOG} 2> /dev/null || true").splitlines() if not s.startswith("down ")]

    def published(before):
        """Waits until publish.sh has uploaded once more after `before` syncs and stopped; checks the order of that upload."""
        tower.wait_until_succeeds(f"test \"$(grep -vc '^down ' {LOG})\" -ge {before + 3}", timeout=300)
        tower.wait_until_succeeds("systemctl show -p ActiveState --value fdroid-publish | grep -qx inactive", timeout=60)
        tower.succeed("systemctl show -p Result --value fdroid-publish | grep -qx success")
        last = uploads()[-3:]
        assert all(s.startswith("sync ") and s.endswith(" repo/ s3://otium-fdroid/repo/") for s in last), last
        assert "--delete-removed" in last[2] and "--delete-removed" not in last[0] + last[1], last

    def drop(source, s3_down=False):
        """Drops source as red.apk the way a CI job does and waits until it's published; with s3_down, the first
        upload fails."""
        before = len(uploads())
        if s3_down:
            tower.succeed("touch /srv/fdroid/tmp/s3-down")
        tower.succeed(f"systemd-run --wait --quiet --uid=gitlab-runner --gid=gitlab-runner cp {source} /srv/fdroid/inbox/red.apk")
        if s3_down:
            tower.wait_until_succeeds(f"grep -q '^down ' {LOG}", timeout=300)
            tower.succeed("rm /srv/fdroid/tmp/s3-down")
        published(before)

    def listed():
        """The versionCodes the index lists for red.apk."""
        return tower.succeed("jq -r '.packages[].versions[] | select(.file.name == \"/red.apk\") | .manifest.versionCode' "
                             "/srv/fdroid/repo/index-v2.json").split()

    with subtest("after boot the store is published once, with nothing in the inbox"):
        published(0)
        tower.succeed("test -f /srv/fdroid/repo/entry.jar")

    with subtest("an APK a job drops in the inbox is published as fdroid: signed index, three syncs to the bucket"):
        drop("${apk}")
        tower.succeed("test -f /srv/fdroid/repo/red.apk && test -z \"$(ls /srv/fdroid/inbox)\"")
        tower.succeed("test -f /srv/fdroid/repo/entry.jar && test -f /srv/fdroid/repo/index-v1.jar")
        tower.succeed("stat -c %U /srv/fdroid/metadata/org.vi_server.red_screen.yml | grep -qx fdroid")
        assert listed() == ["2"]

    with subtest("an APK the index can't take is set aside, and the one it would replace stays published"):
        tower.succeed("head -c 4000 ${apk} > /tmp/broken.apk && chmod 644 /tmp/broken.apk")
        drop("/tmp/broken.apk")
        tower.succeed("cmp /srv/fdroid/repo/red.apk ${apk} && cmp /srv/fdroid/rejected/red.apk /tmp/broken.apk")
        assert listed() == ["2"]

    with subtest("an older build is set aside, and the newer one stays published"):
        drop("${older}")
        tower.succeed("cmp /srv/fdroid/repo/red.apk ${apk} && cmp /srv/fdroid/rejected/red.apk ${older}")
        assert listed() == ["2"]

    with subtest("a run cut short after indexing an older build is checked on the retry: the newer one stays published"):
        tower.succeed("rm -f /srv/fdroid/rejected/* && touch /srv/fdroid/tmp/cut")
        drop("${older}")
        tower.succeed("cmp /srv/fdroid/repo/red.apk ${apk} && cmp /srv/fdroid/rejected/red.apk ${older}")
        assert listed() == ["2"]

    def restarts():
        return int(tower.succeed("systemctl show -p NRestarts --value fdroid-publish"))

    with subtest("a failed upload is tried again until the bucket has it all"):
        drop("${apk}", s3_down=True)
        # Reason: systemd counts restarts from the last start asked for, here the inbox's, so any is this run's
        assert restarts() >= 1
        assert listed() == ["2"]
  '';
}
