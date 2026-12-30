# Hoppy's WireGuard tunnel: the tower's public IPv4 and its only way in (otium ADR §15). What the tower asks for
# itself leaves through the LAN; only replies from the public address go back through the relay.
{ pkgs, ... }:
let
  cfg = import ./cfg.nix;
  # The tunnel's address without its prefix length: 173.211.12.43
  address = builtins.head (builtins.split "/" cfg.wg0.address);
  ip = "${pkgs.iproute2}/bin/ip";
in
{
  networking.wg-quick.interfaces.wg0 = {
    address = [ cfg.wg0.address ];
    privateKeyFile = "/etc/wireguard/wg0.key";
    mtu = 1420;
    # Reason: no default route through the tunnel, so downloads take the LAN; a reply from the public address must
    # go back the way its request came, or the sender drops it
    table = "off";
    # Reason: main's own routes first (suppress_prefixlength 0 skips only its default), so replies to our containers
    # and the LAN stay local; the rest goes back through the tunnel. The rules outlive wg0 when it goes away without
    # postDown, and adding one twice fails and keeps the tunnel down, so postUp deletes any left over first
    postUp = ''
      ${ip} rule del priority 100 2> /dev/null || true
      ${ip} rule del priority 101 2> /dev/null || true
      ${ip} route replace default dev wg0 table 51820
      ${ip} rule add from ${address} lookup main suppress_prefixlength 0 priority 100
      ${ip} rule add from ${address} lookup 51820 priority 101
    '';
    postDown = ''
      ${ip} rule del priority 100 || true
      ${ip} rule del priority 101 || true
    '';
    peers = [ {
      inherit (cfg.wg0.peer) publicKey endpoint;
      allowedIPs = [ "0.0.0.0/0" ];
      persistentKeepalive = 55;
    } ];
  };
  # Reason: replies to the internet leave through the LAN now, so a port the site's router forwarded would answer.
  # Only the LAN opens new connections on its port; IPv6 only link-local, since the tunnel carries no IPv6.
  # Inserted ahead of the open ports; the firewall flushes its chain on each start
  networking.firewall.extraCommands = ''
    for proto in tcp udp; do
      iptables -I nixos-fw -i ${cfg.lan.interface} ! -s ${cfg.lan.subnet} -p $proto \
        -m conntrack --ctstate NEW -j nixos-fw-refuse
      ip6tables -I nixos-fw -i ${cfg.lan.interface} ! -s fe80::/10 -p $proto \
        -m conntrack --ctstate NEW -j nixos-fw-refuse
    done
  '';
}
