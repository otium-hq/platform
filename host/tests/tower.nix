# The tower's own services, in a VM: SSH only on its port and only by key, nothing else open to the LAN,
# containers reach the tower's public address past wg-quick's guard, traffic into the tunnel gets its MSS
# clamped, the runner takes eight jobs at once and its user has docker, kvm and the toolset, jobs see
# /etc/environment and restored files become the runner's, an APK a job drops runs the F-Droid publish, admin
# and the runner SSH in by key to zsh with oh-my-zsh and their own prompt, and root's password works on the
# console but never over SSH. Disks and boot are the real tower's alone (tower-hardware.nix). Keys and the
# password here are throwaway test values.
{ hostPkgs, ... }:
let
  probe = hostPkgs.dockerTools.buildImage {
    name = "probe";
    tag = "test";
    copyToRoot = [ hostPkgs.busybox ];
  };
  # Reason: openssl passwd -6, as restore.sh hashes TOWER_ROOT_PASSWORD; the password is tower-test-password
  rootHash = "$6$GF1WXfxlxV6mAzAh$hopi7SXs4/wE22IRnkH3TV38CwCX8OCDxe2.zD/ROfs4/4e5qoUptPAIHbGWMsumnPmb3WoXvViCC7yCgZOIx0";
  snakeOil = import "${hostPkgs.path}/nixos/tests/ssh-keys.nix" hostPkgs;
in
{
  name = "tower";
  # Reason: runner.nix sets nixpkgs.config (unfree, the Android SDK licence), so each node builds its own pkgs
  node.pkgsReadOnly = false;
  nodes = {
    lan = { pkgs, ... }: {
      virtualisation.vlans = [ 1 ];
      environment.systemPackages = [ pkgs.netcat pkgs.sshpass ];
    };
    tower = { pkgs, ... }: {
      imports = [ ../tower.nix ];
      virtualisation.vlans = [ 1 ];
      virtualisation.memorySize = 3072;
      virtualisation.diskSize = 8192;
      environment.systemPackages = [ pkgs.netcat pkgs.nftables ];
      environment.etc."wireguard/wg0.key" = { text = "eCm1VpKEZxqz1B/gCDYElah2GeM9iIRqNA/RWyaAc1E="; mode = "0400"; };
      # Reason: the hash file exists before NixOS creates root, as on the real tower, where restore.sh's tree
      # lands on /mnt before nixos-install; environment.etc would only arrive after users are made
      system.activationScripts.rootHash.text = "install -m 600 ${pkgs.writeText "root.hash" rootHash} /etc/root-password.hash";
      # Reason: restore.sh's runner files, root-owned and there before NixOS makes the runner, as on the tower
      system.activationScripts.restoreTree.text = ''
        install -d -m 700 /var/lib/gitlab-runner/.ssh
        install -m 600 /dev/null /var/lib/gitlab-runner/.ssh/id_ed25519
        install -m 644 /dev/null /var/lib/gitlab-runner/.gitconfig
        install -D -m 600 /dev/null /opt/arcnode/arcnode-ems-release.keystore
        install -d -m 700 /srv/rom/keys
        install -m 600 /dev/null /srv/rom/keys/testkey.pk8
        install -m 644 /dev/null /srv/rom/keys/keys.mk
        ln -sfn testkey.pk8 /srv/rom/keys/releasekey.pk8
        install -d -m 755 /srv/rom/zips/FP6
        install -m 600 /dev/null /srv/rom/zips/FP6/lineage-FP6.zip
        install -d -m 755 /srv/fdroid/repo /srv/fdroid/metadata
        # Reason: fdroidserver rewrites its APK cache on every publish
        install -d -m 700 /srv/fdroid/tmp
        install -m 600 /dev/null /srv/fdroid/tmp/apkcache.json
        install -m 600 /dev/null /srv/fdroid/config.yml
        install -m 600 /dev/null /srv/fdroid/keystore.p12
        install -m 600 /dev/null /srv/fdroid/repo/old.apk
        echo FDROID_KEYSTORE_PASS=probe > /etc/fdroid.env && chmod 600 /etc/fdroid.env
        install -m 600 /dev/null /etc/environment
        # Reason: a stand-in for backend-engineer-1's publish.sh, reporting what it runs with
        printf '%s\n' '#!/bin/sh' 'set -eu' 'mv inbox/*.apk repo/' \
          '{ id -un; command -v fdroid s3cmd java; ls "$ANDROID_HOME"/build-tools/*/apksigner | head -1; echo "pass=$FDROID_KEYSTORE_PASS"; } > repo/publish.out' \
          > /srv/fdroid/publish.sh
        chmod 700 /srv/fdroid/publish.sh
      '';
      system.activationScripts.users.deps = [ "rootHash" "restoreTree" ];
      # Reason: the LAN node's throwaway key, next to the real one from cfg.nix
      users.users.admin.openssh.authorizedKeys.keys = [ snakeOil.snakeOilPublicKey ];
      users.users.gitlab-runner.openssh.authorizedKeys.keys = [ snakeOil.snakeOilPublicKey ];
    };
  };
  testScript = ''
    start_all()
    for unit in ["wg-quick-wg0", "sshd", "docker", "fail2ban", "mss-clamp"]:
        tower.wait_for_unit(f"{unit}.service")

    with subtest("SSH answers only on its port, by key only"):
        lan.wait_until_succeeds("echo | nc -w 2 tower 8922 | grep -q SSH-2.0")
        lan.fail("nc -z -w 2 tower 22")
        _, refused = lan.execute("ssh -p 8922 -o BatchMode=yes -o StrictHostKeyChecking=no admin@tower true 2>&1")
        assert "Permission denied (publickey)" in refused, refused
        tower.succeed("fail2ban-client status sshd")

    with subtest("a listener on any other port stays closed to the LAN"):
        tower.succeed("systemd-run --unit probe-listener nc -lk 5555")
        tower.wait_for_open_port(5555)
        lan.fail("nc -z -w 2 tower 5555")

    with subtest("containers reach the tower's public address past wg-quick's guard"):
        # Reason: today's runner uses Docker's classic overlay2 store; on the containerd store, a test's first
        # pull of an image intermittently comes back ImageNotFound (ems-analyst's testcontainers)
        tower.succeed("docker info -f '{{.Driver}}' | grep -qx overlay2")
        tower.succeed("docker load < ${probe}")
        tower.succeed("docker network create probe")
        for net in ["bridge", "probe"]:
            tower.succeed(f"docker run --rm --network {net} probe:test sh -c 'echo | nc -w 3 173.211.12.43 8922 | grep -q SSH-2.0'")

    with subtest("TCP into the tunnel gets its MSS clamped to the route's MTU"):
        clamp = tower.succeed("nft list table inet mss_clamp")
        assert 'oifname "wg0" tcp flags syn tcp option maxseg size set rt mtu' in clamp, clamp

    with subtest("the runner user has docker, kvm and the toolset"):
        # Reason: the shell executor runs each job as `bash -l` under the runner's own user, never its login shell
        job = tower.succeed("systemd-run --wait --pipe --quiet --uid=gitlab-runner --gid=gitlab-runner bash -l -c 'docker info >/dev/null && echo job-ok'")
        assert job.strip() == "job-ok", job
        # Reason: what today's Debian runner has and the repos' jobs call
        tools = "cargo rustup pipx semgrep kicad-cli gmsh ccx ngspice rsvg-convert aws kubectl gradle cmake qemu-system-x86_64 xorriso dot cargo-cmd cargo-audit cargo-nextest cargo-tarpaulin cargo-udeps probe-rs"
        # Reason: the ESP32-C3 on the tower's USB is flashed over JTAG (the udev rule) and read over serial (dialout)
        board = "id -nG gitlab-runner | grep -qw dialout || echo dialout; grep -rqs 303a /etc/udev/rules.d/ || echo esp32-udev"
        missing = tower.succeed("systemd-run --wait --pipe --quiet --uid=gitlab-runner --gid=gitlab-runner bash -l -c 'for t in " + tools + "; do command -v $t >/dev/null || echo $t; done; " + board + "'")
        assert missing.strip() == "", "missing: " + missing
        tower.succeed("id -nG gitlab-runner | grep -qw kvm")
        tower.succeed("systemctl show -p Environment gitlab-runner | grep -q 'ANDROID_HOME=.*JAVA_HOME=\\|JAVA_HOME=.*ANDROID_HOME='")
        # Reason: SKiDL looks parts up through its default tool, KiCad 9, whose libraries come only from this variable
        tower.succeed("d=$(systemctl show -p Environment gitlab-runner | grep -o 'KICAD9_SYMBOL_DIR=[^ ]*' | cut -d= -f2); test -f \"$d/Device.kicad_sym\"")
        # Reason: Rust build scripts and Python source builds find system libraries through pkg-config, where today's
        # runner has Debian's -dev packages
        tower.succeed("d=$(systemctl show -p Environment gitlab-runner | grep -o 'PKG_CONFIG_PATH=[^ ]*' | cut -d= -f2); systemd-run --wait --pipe --quiet --uid=gitlab-runner --gid=gitlab-runner -E PKG_CONFIG_PATH=$d bash -l -c 'pkg-config --exists openssl libudev libpq sqlite3 zlib libffi'")
        # Reason: uv's standalone Pythons look for CAs only in Debian's places (hashed /etc/ssl/certs, /etc/ssl/cert.pem)
        tower.succeed("d=$(systemctl show -p Environment gitlab-runner | grep -o 'SSL_CERT_FILE=[^ ]*' | cut -d= -f2); grep -q 'BEGIN CERTIFICATE' \"$d\"")
        # Reason: the React Native repos' Detox tests boot an AVD of the API 33 Play image on the SDK's emulator
        tower.succeed("d=$(systemctl show -p Environment gitlab-runner | grep -o 'ANDROID_HOME=[^ ]*' | cut -d= -f2); test -x \"$d/emulator/emulator\" && test -d \"$d/system-images/android-33/google_apis_playstore/x86_64\"")
        tower.succeed("stat -c %U /srv/rom | grep -qx gitlab-runner")

    with subtest("the runner takes eight jobs at once, as today's"):
        # Reason: gitlab-runner's own default is one; the unit writes the global section before it reads any token
        tower.wait_until_succeeds("grep -qx 'concurrent = 8' /var/lib/gitlab-runner/.gitlab-runner/config.toml", timeout=60)

    with subtest("jobs see /etc/environment, and restored files become the runner's"):
        tower.succeed("systemctl show -p EnvironmentFiles gitlab-runner | grep -q '/etc/environment '")
        for f, mode in [(".ssh", "700"), (".ssh/id_ed25519", "600"), (".gitconfig", "644")]:
            tower.succeed("stat -c '%U %a' /var/lib/gitlab-runner/" + f + " | grep -qx 'gitlab-runner " + mode + "'")
        tower.succeed("stat -c '%U %a' /opt/arcnode/arcnode-ems-release.keystore | grep -qx 'gitlab-runner 600'")
        # Reason: rom's signing keys can never be remade once a phone trusts them; rom's CI signs with them as the runner
        for f, mode in [("", "700"), ("/testkey.pk8", "600"), ("/keys.mk", "644")]:
            tower.succeed("stat -c '%U %a' /srv/rom/keys" + f + " | grep -qx 'gitlab-runner " + mode + "'")
        # Reason: rom's first signed FP6 build, 3 hours to remake; rom's CI writes the next one beside it as the runner
        for f in ["", "/FP6", "/FP6/lineage-FP6.zip"]:
            tower.succeed("stat -c %U /srv/rom/zips" + f + " | grep -qx gitlab-runner")

    with subtest("an APK a job drops in the inbox runs the publish as fdroid, with its tools and env"):
        tower.succeed("systemd-run --wait --quiet --uid=gitlab-runner --gid=gitlab-runner sh -c 'echo apk > /srv/fdroid/inbox/new.apk'")
        tower.wait_until_succeeds("test -s /srv/fdroid/repo/publish.out", timeout=60)
        out = tower.succeed("cat /srv/fdroid/repo/publish.out").split()
        assert out[0] == "fdroid" and len(out) == 6 and out[5] == "pass=probe", out
        tower.succeed("test -f /srv/fdroid/repo/new.apk")
        for f, owner in [("repo/old.apk", "fdroid 600"), ("config.yml", "fdroid 600"), ("keystore.p12", "fdroid 600"), ("publish.sh", "root 755"), ("srclibs", "fdroid 755"), ("tmp", "fdroid 755"), ("tmp/apkcache.json", "fdroid 600"), ("rejected", "fdroid 755")]:
            tower.succeed("stat -c '%U %a' /srv/fdroid/" + f + " | grep -qx '" + owner + "'")

    with subtest("admin and the runner SSH in by key to zsh, oh-my-zsh and their own prompt"):
        lan.succeed("install -D -m 600 ${snakeOil.snakeOilPrivateKey} /root/.ssh/id_ecdsa")
        # Reason: -n, since the driver's shell reads its commands from the VM's console, which ssh would read too
        ssh = "ssh -n -p 8922 -o BatchMode=yes -o StrictHostKeyChecking=no "
        tower.succeed("grep -q sb-mac /etc/ssh/authorized_keys.d/gitlab-runner")
        for user, home, emoji in [("admin", "/home/admin", "%2{⚡%} "), ("gitlab-runner", "/var/lib/gitlab-runner", "%2{🏃%}")]:
            tower.succeed("test -f " + home + "/.zshrc")
            shell = lan.succeed(ssh + user + "@tower 'echo $SHELL'").strip()
            assert shell.endswith("/zsh"), shell
            out = lan.succeed(ssh + user + "@tower \"zsh -i -c 'whence -w omz; print -r -- \\$ZSH_THEME:\\$plugins:\\$PROMPT'\"")
            assert "omz: function" in out, out
            assert out.splitlines()[-1].startswith("robbyrussell:git:" + emoji + "%(?:"), out
        tower.succeed("echo 'export PROBE_SECRET=probe' > /home/admin/.secrets.env")
        assert lan.succeed(ssh + "admin@tower 'echo $PROBE_SECRET'").strip() == "probe"
        tools = lan.succeed(ssh + "gitlab-runner@tower 'command -v uv; echo $JAVA_HOME'").split()
        assert tools[0].endswith("/uv") and tools[1].startswith("/nix/store/"), tools

    # Reason: last, since its failed SSH login counts toward fail2ban's ban of the LAN node
    with subtest("root's password works on the console, never over SSH"):
        tower.wait_until_tty_matches("1", "login: ")
        tower.send_chars("root\n")
        tower.wait_until_tty_matches("1", "Password: ")
        tower.send_chars("tower-test-password\n")
        tower.send_chars("touch /tmp/console-root\n")
        tower.wait_for_file("/tmp/console-root", timeout=120)
        _, refused = lan.execute("sshpass -p tower-test-password ssh -p 8922 -o StrictHostKeyChecking=no -o PubkeyAuthentication=no root@tower true 2>&1")
        assert "Permission denied (publickey)" in refused, refused
  '';
}
