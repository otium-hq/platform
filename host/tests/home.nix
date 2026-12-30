# The owner's home runs next to CI: every app answers over HTTPS at the tower's public address, which only the relay's tunnel
# brings in. A job that eats all the memory it can get is killed, and one that fills the disk doesn't stop Postgres.
# Keys and values are throwaway ones. rootOptions are the real tower's mount options for /.
{ homecloud, rootOptions }:
{ hostPkgs, ... }:
let
  cfg = import ../cfg.nix;
  public = builtins.head (builtins.split "/" cfg.wg0.address);
  values = hostPkgs.callPackage "${homecloud}/tests/home.nix" { };
  sites = {
    matrix = "_matrix/client/versions";
    ntfy = "v1/health";
    openclaw = "readyz";
    paperless = "accounts/login/";
    radicale = ".web/";
    wger = "api/v2/version/";
  };
  domains = [ "example.org" "signup.example.org" ] ++ map (site: "${site}.example.org") (builtins.attrNames sites);
  probe = hostPkgs.dockerTools.buildImage { name = "probe"; tag = "test"; copyToRoot = [ hostPkgs.busybox ]; };
  # On the relay's far side, where the tower's public address is only reachable through the tunnel
  outside = { nodes, ... }: {
    virtualisation.vlans = [ 2 ];
    networking.hosts.${public} = domains;
    networking.interfaces.eth1.ipv4.routes = [ {
      address = public;
      prefixLength = 32;
      via = (builtins.head nodes.relay.networking.interfaces.eth2.ipv4.addresses).address;
    } ];
  };
in
{
  name = "home";
  # Reason: runner.nix sets nixpkgs.config, so each node builds its own pkgs
  node.pkgsReadOnly = false;

  nodes = {
    acme.imports = [ outside "${hostPkgs.path}/nixos/tests/common/acme/server" ];
    phone = { pkgs, ... }: { imports = [ outside ]; environment.systemPackages = [ pkgs.netcat ]; };
    relay = { pkgs, ... }: {
      virtualisation.vlans = [ 1 2 ];
      boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
      # Reason: it also stands in for the site's router, so the tower's own requests (ACME's too) leave through the
      # LAN, NATed, as at the site
      networking.nat = { enable = true; internalInterfaces = [ "eth1" ]; externalInterface = "eth2"; };
      networking.firewall.allowedUDPPorts = [ 51820 ];
      networking.wireguard.interfaces.wg0 = {
        ips = [ "100.64.0.1/32" ];
        listenPort = 51820;
        privateKeyFile = toString (pkgs.writeText "relay.key" "GHbxEVL6dIMixn/4rJF4zwtx/mMCu5SynYWb83nzFko=");
        peers = [ { publicKey = "4pSyh1Kh9MKoieCdqPOmyATYVg6yW0oZ8v4d3FAAWEY="; allowedIPs = [ "${public}/32" ]; } ];
      };
    };
    tower = { lib, nodes, ... }: {
      imports = [ ../tower.nix ../home.nix homecloud.nixosModules.server ];
      virtualisation = {
        vlans = [ 1 ];
        memorySize = 8192;
        cores = 4;
        diskSize = 40960;
        # Reason: the VM has its own disk, so tower-hardware.nix isn't here
        fileSystems."/".options = rootOptions;
      };
      environment.etc."wireguard/wg0.key" = { text = "eCm1VpKEZxqz1B/gCDYElah2GeM9iIRqNA/RWyaAc1E="; mode = "0400"; };
      networking.defaultGateway = nodes.relay.networking.primaryIPAddress;
      networking.wg-quick.interfaces.wg0.peers = lib.mkForce [ {
        publicKey = "gKmsF7qfx/XSOkjI4sEpfibixJOhBjNEcfRpFbD5YR4=";
        endpoint = "${nodes.relay.networking.primaryIPAddress}:51820";
        allowedIPs = [ "0.0.0.0/0" ];
        persistentKeepalive = 25;
      } ];
      systemd.tmpfiles.rules = [ "C /boot/otium-home.json 0600 - - - ${values}" ];
      services.caddy.acmeCA = "https://${nodes.acme.test-support.acme.caDomain}/dir";
      security.pki.certificateFiles = [ nodes.acme.test-support.acme.caCert ];
      # Reason: the real limit is bigger than this whole VM
      systemd.slices.ci.sliceConfig.MemoryMax = lib.mkForce "1G";
      # Reason: NixOS tests panic on any OOM, a slice's too; the real tower, like this one, kills inside the slice
      boot.kernel.sysctl."vm.panic_on_oom" = 0;
    };
  };

  testScript = ''
    import json

    SITES: dict[str, str] = json.loads('${builtins.toJSON sites}')
    AS_JOB = "systemd-run --slice=ci.slice --wait --pipe --quiet --uid=gitlab-runner --gid=gitlab-runner"

    def every_app_answers(timeout: int) -> None:
        for site, path in SITES.items():
            phone.wait_until_succeeds(f"curl -sS --fail --max-time 10 -o /dev/null --cacert /tmp/ca.pem https://{site}.example.org/{path}", timeout=timeout)

    def slice_of(container: str) -> str:
        pid = tower.succeed(f"docker inspect -f '{{{{.State.Pid}}}}' {container}").strip()
        return tower.succeed(f"cat /proc/{pid}/cgroup").strip().removeprefix("0::/").split("/")[0]

    start_all()
    phone.wait_until_succeeds("curl -sk https://acme.test:15000/roots/0 > /tmp/ca.pem && grep -q BEGIN /tmp/ca.pem", timeout=120)
    tower.wait_for_unit("wg-quick-wg0.service")
    tower.wait_for_unit("owner-accounts.service", timeout=900)

    with subtest("every app answers over HTTPS at the public address, through the tunnel, and nothing else does"):
        # Reason: OpenClaw starts last, after wger's first start and its connector; homecloud's tests give it 300 s too
        every_app_answers(300)
        phone.succeed("ip route get ${public} | grep ' via '")  # by the relay, not straight to the tower
        for port in [80, 443]:
            phone.succeed(f"nc -z -w 5 ${public} {port}")
        for port in [2586, 5232, 5432, 8008, 8010, 8011, 8787, 8788, 18789]:
            phone.fail(f"nc -z -w 2 ${public} {port}")

    with subtest("without a backup nothing fails, and the owner gets no message about it, not even after a week"):
        tower.succeed("touch -d '8 days ago' /var/lib/otium/home.json", "systemctl start restic-backups-home.service backup-watch.service")
        failed = tower.succeed("systemctl list-units --failed --plain --no-legend").splitlines()
        assert [unit for unit in failed if not unit.startswith("gitlab-runner")] == [], failed  # it has no tokens here
        messages = "select count(*) from events where type = 'm.room.message'"
        assert tower.succeed(f"runuser -u postgres -- psql -tAc \"{messages}\" synapse").strip() == "0"

    with subtest("the home runs outside CI's slice with its memory protected, and jobs inside it"):
        home = tower.succeed("docker ps --format '{{.Names}}'").split()
        assert len(home) >= 5, home
        assert {name: slice_of(name) for name in home} == {name: "system.slice" for name in home}
        for unit in ["gitlab-runner", "nix-daemon"]:
            tower.succeed(f"systemctl show -P Slice {unit}.service | grep -x ci.slice")
        assert tower.succeed("systemctl show -P MemoryLow system.slice").strip() == str(10 * 1024**3)
        tower.succeed("docker load < ${probe}")
        tower.succeed(f"{AS_JOB} docker run -d --name job probe:test sleep 600")
        assert slice_of("job") == "ci.slice", slice_of("job")
        tower.succeed("docker rm -f job")

    with subtest("a job that eats all the memory it can get is killed, and the home goes on"):
        started = tower.succeed("systemctl show -P ActiveEnterTimestampMonotonic postgresql docker-synapse docker-paperless")
        tower.fail(f"{AS_JOB} docker run --rm --name job probe:test tail /dev/zero", timeout=120)
        tower.succeed("grep -E '^oom_kill [1-9]' /sys/fs/cgroup/ci.slice/memory.events")
        every_app_answers(30)
        assert tower.succeed("systemctl show -P ActiveEnterTimestampMonotonic postgresql docker-synapse docker-paperless") == started

    with subtest("jobs that fill the disk, as the runner or as root in a container, don't stop Postgres"):
        tower.succeed(f"{AS_JOB} fallocate -l $(($(df --output=avail -B 1M / | tail -n 1) - 200))M /srv/rom/full")
        tower.fail(f"{AS_JOB} dd if=/dev/zero of=/srv/rom/rest bs=1M", timeout=120)
        tower.fail(f"{AS_JOB} docker run --rm -v /srv/rom:/out probe:test dd if=/dev/zero of=/out/more bs=1M count=100")
        tower.succeed("test $(df --output=avail -B 1M / | tail -n 1) -lt 5")
        tower.succeed(
            "runuser -u postgres -- psql -v ON_ERROR_STOP=1 synapse -c \"create table proof as select repeat('x', 1000) from generate_series(1, 50000)\" -c checkpoint",
        )
        every_app_answers(30)
  '';
}
