# Hoppy's WireGuard tunnel: the tower's public IPv4 (otium ADR §15). As wg-quick did on Debian, all traffic
# leaves through the relay; wg-quick's fwmark rule keeps the tunnel's own packets on the LAN route.
let
  cfg = import ./cfg.nix;
in
{
  networking.wg-quick.interfaces.wg0 = {
    address = [ cfg.wg0.address ];
    privateKeyFile = "/etc/wireguard/wg0.key";
    mtu = 1420;
    peers = [ {
      inherit (cfg.wg0.peer) publicKey endpoint;
      allowedIPs = [ "0.0.0.0/0" ];
      persistentKeepalive = 55;
    } ];
  };
}
