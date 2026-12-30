# Kromite's pick-up in a VM: kromite.sh reads a stand-in for GitHub's latest release and, as gitlab-runner like the
# hourly CI job, takes the APK into the inbox only if it matches SHA256SUMS, the pinned signer, the package and a
# higher versionCode than the public store's; it keeps the tag once the public index lists it. The APK is a real one
# from f-droid.org, whose signer and package stand in for Kromite's. publish.sh stays off: what the script drops stays
# in the inbox, and the test writes the stand-in public index itself.
{ hostPkgs, ... }:
let
  # Reason: the store test's app (8.6 KB), so apksigner and aapt2 read a real signature and manifest
  apk = hostPkgs.fetchurl {
    url = "https://f-droid.org/repo/org.vi_server.red_screen_2.apk";
    sha256 = "5d1131f6c1b93c6bee9731d1b08d60b82e1162e809c2a8595981660a64a0cbbd";
  };
  signer = "b9a9bdf27b4ab9c43a0c25d012ff7a3065703d64d45be5ecde378e76491cf100";
  package = "org.vi_server.red_screen";
in
{
  name = "kromite";
  # Reason: the build tools come from toolset.nix's SDK, which needs the licence and unfree in this node's pkgs
  node.pkgsReadOnly = false;
  nodes.tower = { pkgs, lib, ... }: {
    imports = [ ../fdroid.nix ];
    nixpkgs.config = { allowUnfree = true; android_sdk.accept_license = true; };
    virtualisation.memorySize = 2048;
    users.users.gitlab-runner = { isSystemUser = true; group = "gitlab-runner"; };
    users.groups.gitlab-runner = { };
    systemd.paths.fdroid-publish.enable = lib.mkForce false;
    environment.systemPackages = [ pkgs.curl pkgs.jq pkgs.jdk21 ];
    environment.variables = { inherit ((import ../toolset.nix pkgs).env) ANDROID_HOME JAVA_HOME; };
    # GitHub's API and downloads, from /srv/github
    systemd.services.github = {
      wantedBy = [ "multi-user.target" ];
      preStart = "mkdir -p /srv/github";
      serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -m http.server 8000 --bind 127.0.0.1 --directory /srv/github";
    };
  };
  testScript = { nodes, ... }: ''
    import json

    GITHUB = "http://127.0.0.1:8000"
    ENV = "ANDROID_HOME=${nodes.tower.environment.variables.ANDROID_HOME} JAVA_HOME=${nodes.tower.environment.variables.JAVA_HOME}"
    INBOX = "/srv/fdroid/inbox"
    STATE = "/var/lib/kromite"

    def release(tag):
        """Makes tag GitHub's latest release, with the test APK and its SHA256SUMS."""
        tower.succeed(f"mkdir -p /srv/github/{tag} && cp ${apk} /srv/github/{tag}/arm64_ChromePublic.apk")
        tower.succeed(f"cd /srv/github/{tag} && sha256sum arm64_ChromePublic.apk > SHA256SUMS")
        assets = [{"name": n, "browser_download_url": f"{GITHUB}/{tag}/{n}"} for n in ["arm64_ChromePublic.apk", "SHA256SUMS"]]
        latest = json.dumps({"tag_name": tag, "assets": assets})
        tower.succeed(f"echo '{latest}' > /srv/github/latest")

    def index(code):
        """A public index-v2.json that lists the package at versionCode code, or not at all for None."""
        versions = {} if code is None else {"0" * 64: {"manifest": {"versionCode": code}}}
        return json.dumps({"packages": {"${package}": {"versions": versions}}})

    def store(code):
        tower.succeed(f"echo '{index(code)}' > /srv/github/index-v2.json")

    def store_once_dropped(code):
        """Stands in for publish.sh: the public index lists code a moment after the APK lands in the inbox."""
        tower.succeed(f"(until [ -e {INBOX}/${package}.apk ]; do sleep 1; done; sleep 2; "
                      f"echo '{index(code)}' > /srv/github/index-v2.json) > /dev/null 2>&1 &")

    def pick_up(*args, signer="${signer}", package="${package}", wait=60):
        """Runs kromite.sh as the CI job does, with wait seconds for the public index: (exit status, output)."""
        return tower.execute(f"runuser -u gitlab-runner -- env {ENV} KROMITE_API={GITHUB}/latest KROMITE_SIGNER={signer} "
                             f"KROMITE_PACKAGE={package} KROMITE_STATE={STATE} FDROID_REPO_URL={GITHUB} KROMITE_WAIT={wait} "
                             f"bash ${../fdroid/kromite.sh} {' '.join(args)} 2>&1")

    def downloads(tag):
        return int(tower.succeed(f"journalctl -u github | grep -c 'GET /{tag}/arm64' || true"))

    def kept_tag():
        return tower.succeed(f"cat {STATE}/tag").strip()

    tower.wait_for_unit("github.service")
    # Reason: the runner's own home holds its state on the tower
    tower.succeed(f"install -d -o gitlab-runner {STATE}")
    tower.wait_for_open_port(8000)

    with subtest("a new release: --check stops before the inbox, then it lands there and its tag is kept once the public "
                 "store lists it; the same tag isn't downloaded again"):
        release("v1")
        store(None)
        status, out = pick_up("--check")
        assert status == 0, out
        tower.succeed(f"test -z \"$(ls -A {INBOX})\" && test ! -e {STATE}/tag")
        store_once_dropped(2)
        status, out = pick_up()
        assert status == 0, out
        tower.succeed(f"cmp {INBOX}/${package}.apk ${apk}")
        tower.succeed(f"stat -c '%U %a' {INBOX}/${package}.apk | grep -qx 'gitlab-runner 644'")
        assert kept_tag() == "v1"
        tower.succeed(f"test \"$(ls -A {STATE})\" = tag && test -z \"$(ls -A {INBOX} | grep -v ${package}.apk)\"")
        before = downloads("v1")
        status, out = pick_up()
        assert status == 0 and downloads("v1") == before, out

    with subtest("a release the public store doesn't list in time turns red and keeps no tag, so the next hour tries again"):
        tower.succeed(f"rm {INBOX}/${package}.apk")
        store(1)
        release("v2")
        status, out = pick_up(wait=6)
        assert status == 1 and "public store" in out, out
        assert kept_tag() == "v1"
        before = downloads("v2")
        status, out = pick_up(wait=6)
        assert status == 1 and downloads("v2") == before + 1, out

    with subtest("a release whose versionCode the public store already has stops green"):
        tower.succeed(f"rm {INBOX}/${package}.apk")
        store(2)
        release("v3")
        status, out = pick_up()
        assert status == 0 and "already" in out, out
        tower.succeed(f"test -z \"$(ls -A {INBOX})\"")
        assert kept_tag() == "v3"

    with subtest("another signer is refused: nothing in the inbox, the tag stays"):
        release("v4")
        status, out = pick_up(signer="0" * 64)
        assert status == 1 and "signer" in out, out
        tower.succeed(f"test -z \"$(ls -A {INBOX})\"")
        assert kept_tag() == "v3"

    with subtest("another package is refused: nothing in the inbox, the tag stays"):
        status, out = pick_up(package="org.askanen.kromite")
        assert status == 1 and "package" in out, out
        tower.succeed(f"test -z \"$(ls -A {INBOX})\"")
        assert kept_tag() == "v3"
  '';
}
