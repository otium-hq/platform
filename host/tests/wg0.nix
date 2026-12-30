# The tower answers at its public address only through the relay's tunnel, large transfers and QUIC included; what
# it asks for itself leaves through the LAN with its own address, tunnel up or down; the tunnel comes back after wg0
# went away on its own; and on the LAN port only the LAN opens new connections, over IPv6 too. The router stands in
# for the site's, as if it forwarded every port to the tower; the relay sits past it, as Hoppy's endpoint does. Keys
# here are throwaway test keys.
let
  # Reason: the tower's real port and subnet (cfg.nix), so the firewall rule runs as written
  towerLan = "10.3.4.208";
  routerLan = "10.3.4.1";
  # Reason: a node's address on its second vlan; primaryIPAddress only gives the first
  vlan2Address = node: (builtins.head node.networking.interfaces.eth2.ipv4.addresses).address;
  v6 = node: iface: (builtins.head node.networking.interfaces.${iface}.ipv6.addresses).address;
in
{
  name = "wg0";
  nodes = {
    router = { lib, pkgs, ... }: {
      virtualisation.vlans = [ 1 2 ];
      networking.interfaces.eth1.ipv4.addresses = lib.mkForce [ { address = routerLan; prefixLength = 24; } ];
      boot.kernel.sysctl = { "net.ipv4.ip_forward" = 1; "net.ipv6.conf.all.forwarding" = 1; };
      environment.systemPackages = [ pkgs.netcat ];
    };
    relay = { pkgs, nodes, ... }: {
      virtualisation.vlans = [ 2 ];
      networking.defaultGateway = vlan2Address nodes.router;
      networking.interfaces.eth1.ipv6.routes = [
        { address = "2001:db8:1::"; prefixLength = 64; via = v6 nodes.router "eth2"; }
      ];
      environment.systemPackages = [ pkgs.curlHTTP3 pkgs.netcat pkgs.python3 ];
      networking.firewall.allowedUDPPorts = [ 51820 ];
      # Reason: stands in for the internet; its log shows which address the tower's own requests come from
      networking.firewall.allowedTCPPorts = [ 9000 ];
      networking.wireguard.interfaces.wg0 = {
        ips = [ "100.64.0.1/32" ];
        listenPort = 51820;
        privateKeyFile = toString (pkgs.writeText "relay.key" "GHbxEVL6dIMixn/4rJF4zwtx/mMCu5SynYWb83nzFko=");
        peers = [ { publicKey = "4pSyh1Kh9MKoieCdqPOmyATYVg6yW0oZ8v4d3FAAWEY="; allowedIPs = [ "173.211.12.43/32" ]; } ];
      };
    };
    tower = { lib, pkgs, nodes, ... }: {
      imports = [ ../wg0.nix ];
      virtualisation.vlans = [ ];
      virtualisation.interfaces.enp36s0 = { vlan = 1; assignIP = true; };
      networking.interfaces.enp36s0.ipv4.addresses = lib.mkForce [ { address = towerLan; prefixLength = 24; } ];
      networking.defaultGateway = { address = routerLan; interface = "enp36s0"; };
      # Reason: QEMU's own eth0 hands every VM a default IPv6 route that wins over a static one, so the other side's
      # subnet gets its own route
      networking.interfaces.enp36s0.ipv6.routes = [
        { address = "2001:db8:2::"; prefixLength = 64; via = v6 nodes.router "eth1"; }
      ];
      environment.systemPackages = [ pkgs.curl ];
      environment.etc."wireguard/wg0.key" = { text = "eCm1VpKEZxqz1B/gCDYElah2GeM9iIRqNA/RWyaAc1E="; mode = "0400"; };
      # Reason: the relay stands in for Hoppy, so the peer is the test relay instead of cfg.nix's
      networking.wg-quick.interfaces.wg0.peers = lib.mkForce [ {
        publicKey = "gKmsF7qfx/XSOkjI4sEpfibixJOhBjNEcfRpFbD5YR4=";
        endpoint = "${nodes.relay.networking.primaryIPAddress}:51820";
        allowedIPs = [ "0.0.0.0/0" ];
        persistentKeepalive = 25;
      } ];
      services.openssh = { enable = true; ports = [ 8922 ]; };
      # Reason: stands in for the home's Caddy, which opens 80 and 443 (QUIC too) on every interface (homecloud)
      services.caddy = {
        enable = true;
        openFirewall = true;
        virtualHosts."https://173.211.12.43".extraConfig = ''
          tls internal
          handle /up {
            reverse_proxy 127.0.0.1:9001
          }
          handle {
            root * /srv/blob
            file_server
          }
        '';
      };
      # Reason: proves an upload arrived whole; answers a PUT with its body's sha256
      systemd.services.upload = {
        wantedBy = [ "multi-user.target" ];
        script = "${pkgs.python3}/bin/python3 ${pkgs.writeText "upload.py" ''
          import hashlib
          from http.server import BaseHTTPRequestHandler, HTTPServer

          class Upload(BaseHTTPRequestHandler):
              def do_PUT(self) -> None:
                  body = self.rfile.read(int(self.headers["Content-Length"]))
                  digest = hashlib.sha256(body).hexdigest().encode()
                  self.send_response(200)
                  self.send_header("Content-Length", str(len(digest)))
                  self.end_headers()
                  self.wfile.write(digest)

          HTTPServer(("127.0.0.1", 9001), Upload).serve_forever()
        ''}";
      };
    };
  };
  testScript = { nodes, ... }:
    let
      relayWan = nodes.relay.networking.primaryIPAddress;
      towerV6 = v6 nodes.tower "enp36s0";
    in
    ''
      start_all()
      relay.wait_for_unit("wireguard-wg0.service")
      for unit in ["wg-quick-wg0", "sshd", "caddy", "upload"]:
          tower.wait_for_unit(f"{unit}.service")
      tower.wait_for_open_port(443)
      tower.succeed("mkdir -p /srv/blob && head -c 8000000 /dev/urandom > /srv/blob/big && chmod 644 /srv/blob/big")
      big = tower.succeed("sha256sum /srv/blob/big | cut -d' ' -f1").strip()
      relay.succeed("python3 -m http.server 9000 > /tmp/seen.log 2>&1 &")
      relay.wait_for_open_port(9000)

      with subtest("the public address answers through the tunnel, large transfers and QUIC included"):
          relay.wait_until_succeeds("echo | nc -w 2 173.211.12.43 8922 | grep -q SSH-2.0", timeout=120)
          got = relay.succeed("curl -skf --http1.1 https://173.211.12.43/big | sha256sum | cut -d' ' -f1").strip()
          assert got == big, f"download over TCP: {got} != {big}"
          got = relay.succeed("curl -skf --http3-only https://173.211.12.43/big | sha256sum | cut -d' ' -f1").strip()
          assert got == big, f"download over QUIC: {got} != {big}"
          relay.succeed("head -c 8000000 /dev/urandom > /tmp/up")
          sent = relay.succeed("sha256sum /tmp/up | cut -d' ' -f1").strip()
          got = relay.succeed("curl -skf --http1.1 -T /tmp/up https://173.211.12.43/up").strip()
          assert got == sent, f"upload: {got} != {sent}"

      with subtest("what the tower asks for itself leaves through the LAN, with its own address"):
          tower.succeed("curl -sf --max-time 5 http://${relayWan}:9000/")
          relay.succeed("grep -q '^${towerLan} ' /tmp/seen.log")

      def lan_port_only_lan() -> None:
          # Reason: ping proves the path both ways, so a failed connect is the firewall, not the route
          relay.succeed("ping -c 1 -W 2 ${towerLan}")
          relay.succeed("ping -6 -c 1 -W 2 ${towerV6}")
          for port in [8922, 443]:
              router.succeed(f"nc -z -w 2 ${towerLan} {port}")
              relay.fail(f"nc -z -w 2 ${towerLan} {port}")
              relay.fail(f"nc -6 -z -w 2 ${towerV6} {port}")

      with subtest("on the LAN port only the LAN gets in"):
          lan_port_only_lan()

      with subtest("the tunnel comes back after wg0 went away without its postDown, which leaves its rules behind"):
          tower.succeed("ip link del wg0")
          tower.succeed("systemctl restart wg-quick-wg0.service")
          relay.wait_until_succeeds("echo | nc -w 2 173.211.12.43 8922 | grep -q SSH-2.0", timeout=60)
          for priority in [100, 101]:
              assert tower.succeed(f"ip rule show pref {priority} | wc -l").strip() == "1"

      with subtest("with the tunnel down the tower still gets out, and still only the LAN gets in"):
          tower.succeed("systemctl stop wg-quick-wg0.service")
          tower.succeed("curl -sf --max-time 5 http://${relayWan}:9000/")
          lan_port_only_lan()
    '';
}
