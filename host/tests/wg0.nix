# The tower is reachable at its public address only through the relay's tunnel, and all its traffic leaves
# through it, as on Hoppy. The relay sits past a router, as Hoppy's endpoint does, so the tunnel's own packets
# take the tower's default route. Keys here are throwaway test keys.
let
  # Reason: a node's address on its second vlan; primaryIPAddress only gives the first
  vlan2Address = node: (builtins.head node.networking.interfaces.eth2.ipv4.addresses).address;
in
{
  name = "wg0";
  nodes = {
    router = {
      virtualisation.vlans = [ 1 2 ];
      boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
    };
    relay = { pkgs, nodes, ... }: {
      virtualisation.vlans = [ 2 ];
      networking.defaultGateway = vlan2Address nodes.router;
      environment.systemPackages = [ pkgs.netcat ];
      networking.firewall.allowedUDPPorts = [ 51820 ];
      networking.wireguard.interfaces.wg0 = {
        ips = [ "100.64.0.1/32" ];
        listenPort = 51820;
        privateKeyFile = toString (pkgs.writeText "relay.key" "GHbxEVL6dIMixn/4rJF4zwtx/mMCu5SynYWb83nzFko=");
        peers = [ { publicKey = "4pSyh1Kh9MKoieCdqPOmyATYVg6yW0oZ8v4d3FAAWEY="; allowedIPs = [ "173.211.12.43/32" ]; } ];
      };
    };
    tower = { lib, nodes, ... }: {
      imports = [ ../wg0.nix ];
      virtualisation.vlans = [ 1 ];
      networking.defaultGateway = nodes.router.networking.primaryIPAddress;
      environment.etc."wireguard/wg0.key" = { text = "eCm1VpKEZxqz1B/gCDYElah2GeM9iIRqNA/RWyaAc1E="; mode = "0400"; };
      # Reason: the relay stands in for Hoppy, so the peer is the test relay instead of cfg.nix's
      networking.wg-quick.interfaces.wg0.peers = lib.mkForce [ {
        publicKey = "gKmsF7qfx/XSOkjI4sEpfibixJOhBjNEcfRpFbD5YR4=";
        endpoint = "${nodes.relay.networking.primaryIPAddress}:51820";
        allowedIPs = [ "0.0.0.0/0" ];
        persistentKeepalive = 25;
      } ];
      services.openssh = { enable = true; ports = [ 8922 ]; };
    };
  };
  testScript = ''
    start_all()
    relay.wait_for_unit("wireguard-wg0.service")
    tower.wait_for_unit("wg-quick-wg0.service")
    tower.wait_for_unit("sshd.service")
    tower.succeed("ip route get 1.1.1.1 | grep -q 'dev wg0'")
    relay.wait_until_succeeds("echo | nc -w 2 173.211.12.43 8922 | grep -q SSH-2.0", timeout=120)
  '';
}
