# GitHub apps' pick-up in a VM (github-apps.md): github-app.sh reads a stand-in for GitHub's release list and, as
# gitlab-runner like the hourly CI job, takes an app's APK into the inbox only from the newest release that counts, if
# it matches its checksum file, the pinned signer, the package and a higher versionCode than the public store's; it
# keeps the tag once the public index lists it. The APK is a real one from f-droid.org, whose signer and package stand
# in for the apps'. publish.sh stays off: what the script drops stays in the inbox, and the test writes the stand-in
# public index itself.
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
  name = "github-apps";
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
    STATE = "/var/lib/github-apps"
    # Reason: "every" takes every release and has a SHA256SUMS like Kromite's; "bwpm" takes only -bwpm tags and its
    # checksum file names the build path, like Bitwarden's, whose repo also releases its authenticator as -bwa
    APPS = {
        "every": {"repo": "test/every", "tag": "", "apk": "arm64.apk", "sums": "SHA256SUMS"},
        "bwpm": {"repo": "test/bwpm", "tag": "-bwpm$", "apk": "app-fdroid.apk", "sums": "app-fdroid.apk-sha256.txt"},
    }
    BUILT = {"every": "", "bwpm": "app/build/outputs/apk/fdroid/release/"}
    RELEASES = {app: [] for app in APPS}

    def release(app, tag, prerelease=False, files=True):
        """Puts tag on top of app's GitHub release list; with files, it carries the test APK and its checksum file."""
        a = APPS[app]
        tower.succeed(f"mkdir -p /srv/github/{tag} && cp ${apk} /srv/github/{tag}/{a['apk']}")
        tower.succeed(f"cd /srv/github/{tag} && echo \"$(sha256sum {a['apk']} | cut -d ' ' -f 1)  {BUILT[app]}{a['apk']}\" > {a['sums']}")
        names = [a["apk"], a["sums"]] if files else ["notes.txt"]
        assets = [{"name": n, "browser_download_url": f"{GITHUB}/{tag}/{n}"} for n in names]
        RELEASES[app].insert(0, {"tag_name": tag, "draft": False, "prerelease": prerelease, "assets": assets})
        tower.succeed(f"mkdir -p /srv/github/repos/{a['repo']} && echo '{json.dumps(RELEASES[app])}' > /srv/github/repos/{a['repo']}/releases")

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

    def pick_up(app, *args, signer="${signer}", package="${package}", wait=60):
        """Runs github-app.sh for app as the CI job does, with wait seconds for the public index: (exit status, output)."""
        apps = {name: {**a, "signer": signer, "package": package} for name, a in APPS.items()}
        tower.succeed(f"echo '{json.dumps(apps)}' > /srv/apps.json")
        return tower.execute(f"runuser -u gitlab-runner -- env {ENV} GITHUB_APPS=/srv/apps.json GITHUB_API={GITHUB} "
                             f"GITHUB_APPS_STATE={STATE} FDROID_REPO_URL={GITHUB} GITHUB_APPS_WAIT={wait} "
                             f"bash ${../fdroid/github-app.sh} {app} {' '.join(args)} 2>&1")

    def downloads(tag):
        """GETs of tag's files: two for each run that downloads it."""
        return int(tower.succeed(f"journalctl -u github | grep -c 'GET /{tag}/' || true"))

    def kept_tag(app):
        return tower.succeed(f"cat {STATE}/{app}/tag").strip()

    def inbox_empty():
        tower.succeed(f"test -z \"$(ls -A {INBOX})\"")

    tower.wait_for_unit("github.service")
    # Reason: the runner's own home holds its state on the tower
    tower.succeed(f"install -d -o gitlab-runner {STATE}")
    tower.wait_for_open_port(8000)

    with subtest("a new release: --check stops before the inbox, then it lands there and its tag is kept once the public "
                 "store lists it; the same tag isn't downloaded again"):
        release("every", "v1")
        store(None)
        status, out = pick_up("every", "--check")
        assert status == 0, out
        inbox_empty()
        tower.succeed(f"test ! -e {STATE}/every/tag")
        store_once_dropped(2)
        status, out = pick_up("every")
        assert status == 0, out
        tower.succeed(f"cmp {INBOX}/${package}.apk ${apk}")
        tower.succeed(f"stat -c '%U %a' {INBOX}/${package}.apk | grep -qx 'gitlab-runner 644'")
        assert kept_tag("every") == "v1"
        tower.succeed(f"test \"$(ls -A {STATE}/every)\" = tag && test -z \"$(ls -A {INBOX} | grep -v ${package}.apk)\"")
        before = downloads("v1")
        status, out = pick_up("every")
        assert status == 0 and downloads("v1") == before, out

    with subtest("a release the public store doesn't list in time turns red and keeps no tag, so the next hour tries again"):
        tower.succeed(f"rm {INBOX}/${package}.apk")
        store(1)
        release("every", "v2")
        status, out = pick_up("every", wait=6)
        assert status == 1 and "public store" in out, out
        assert kept_tag("every") == "v1"
        before = downloads("v2")
        status, out = pick_up("every", wait=6)
        assert status == 1 and downloads("v2") == before + 2, out

    with subtest("a release whose versionCode the public store already has stops green"):
        tower.succeed(f"rm {INBOX}/${package}.apk")
        store(2)
        release("every", "v3")
        status, out = pick_up("every")
        assert status == 0 and "already" in out, out
        inbox_empty()
        assert kept_tag("every") == "v3"

    with subtest("a lower versionCode than the public store's is refused: nothing in the inbox, the tag stays"):
        store(3)
        release("every", "v4")
        status, out = pick_up("every")
        assert status == 1 and "lower" in out, out
        inbox_empty()
        assert kept_tag("every") == "v3"

    with subtest("another signer is refused: nothing in the inbox, the tag stays"):
        status, out = pick_up("every", signer="0" * 64)
        assert status == 1 and "signer" in out, out
        inbox_empty()
        assert kept_tag("every") == "v3"

    with subtest("another package is refused: nothing in the inbox, the tag stays"):
        status, out = pick_up("every", package="org.askanen.kromite")
        assert status == 1 and "package" in out, out
        inbox_empty()
        assert kept_tag("every") == "v3"

    with subtest("only the newest release that counts is taken: a newer -bwa, a prerelease and a release without the APK "
                 "are passed over and never downloaded; the other app's tag stays its own"):
        store(1)
        release("bwpm", "v1-bwpm")
        release("bwpm", "v2-bwpm", files=False)
        release("bwpm", "v3-bwa")
        release("bwpm", "v4-bwpm", prerelease=True)
        store_once_dropped(2)
        status, out = pick_up("bwpm")
        assert status == 0, out
        tower.succeed(f"cmp {INBOX}/${package}.apk ${apk}")
        assert kept_tag("bwpm") == "v1-bwpm" and kept_tag("every") == "v3"
        assert [downloads(t) for t in ["v2-bwpm", "v3-bwa", "v4-bwpm"]] == [0, 0, 0], out
  '';
}
