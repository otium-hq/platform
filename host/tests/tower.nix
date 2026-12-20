# The tower's own services, in a VM: SSH only on its port and only by key, nothing else open to the LAN,
# containers reach the tower's public address past wg-quick's guard, traffic into the tunnel gets its MSS
# clamped, and the runner user has docker, kvm and the toolset. Disks, boot and NVIDIA are the real tower's
# alone (tower-hardware.nix). Keys here are throwaway test keys.
{ hostPkgs, ... }:
let
  probe = hostPkgs.dockerTools.buildImage {
    name = "probe";
    tag = "test";
    copyToRoot = [ hostPkgs.busybox ];
  };
in
{
  name = "tower";
  # Reason: runner.nix sets nixpkgs.config (unfree, the Android SDK licence), so each node builds its own pkgs
  node.pkgsReadOnly = false;
  nodes = {
    lan = { pkgs, ... }: {
      virtualisation.vlans = [ 1 ];
      environment.systemPackages = [ pkgs.netcat ];
    };
    tower = { pkgs, ... }: {
      imports = [ ../tower.nix ];
      virtualisation.vlans = [ 1 ];
      virtualisation.memorySize = 3072;
      virtualisation.diskSize = 8192;
      environment.systemPackages = [ pkgs.netcat pkgs.nftables ];
      environment.etc."wireguard/wg0.key" = { text = "eCm1VpKEZxqz1B/gCDYElah2GeM9iIRqNA/RWyaAc1E="; mode = "0400"; };
    };
  };
  testScript = ''
    start_all()
    for unit in ["wg-quick-wg0", "sshd", "docker", "fail2ban", "tailscaled", "mss-clamp"]:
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
        tower.succeed("docker load < ${probe}")
        tower.succeed("docker network create probe")
        for net in ["bridge", "probe"]:
            tower.succeed(f"docker run --rm --network {net} probe:test sh -c 'echo | nc -w 3 173.211.12.43 8922 | grep -q SSH-2.0'")

    with subtest("TCP into the tunnel gets its MSS clamped to the route's MTU"):
        clamp = tower.succeed("nft list table inet mss_clamp")
        assert 'oifname "wg0" tcp flags syn tcp option maxseg size set rt mtu' in clamp, clamp

    with subtest("the runner user has docker, kvm and the toolset"):
        tower.succeed("su -s /bin/sh gitlab-runner -c 'docker info' >/dev/null")
        tower.succeed("id -nG gitlab-runner | grep -qw kvm")
        tower.succeed("systemctl show -p Environment gitlab-runner | grep -q 'ANDROID_HOME=.*JAVA_HOME=\\|JAVA_HOME=.*ANDROID_HOME='")
        tower.succeed("stat -c %U /srv/rom | grep -qx gitlab-runner")
  '';
}
