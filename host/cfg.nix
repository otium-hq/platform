# The tower's own values; none are secret. Secrets are files written onto the tower at install.
{
  ssh = {
    port = 8922;
    keys = [ "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQDG28rqEvUdc7MflyOigVTZzY9kxePErHTKtBTbSwiKGwqmS6E6MWkDS8JMI+HsmAF4j3CPwVXPqw9V2T9c/tnA5gwjiLLGYmX8nvzPIHmS8W6RI2ztBq8UKAC8ZvkFEuXQCO+uzCDw5c+5Si2DT5rG2dciQHxO+cfPtnO3nSspxghx+V3oXCq/M3u8rELTtcbSjg1O5cecLt4kTQYtSUe0mlXA4r0beJCqvW2Eg4495SNOur4J9rcKzWmTksGhLO/1xJVyMnZz25iw0Pjsxtr3mRGmiPVrd3gZUfNT9KRBD78V0xoP81XdYR0hPai4VSXiQCXGp+/HsWad2Uy3cXaV sb-mac" ];
  };
  # GitLab runners on this host; each reads its glrt- token from /etc/gitlab-runner/<name>.env
  runners = [ "engineering-with-ai" "otium" "otium-hq" "arcnode" ];
  # The wired port on the site's LAN, its subnet, and the address the router's DHCP gives it
  lan = {
    interface = "enp36s0";
    mac = "d0:50:99:dd:4a:5a";
    subnet = "10.3.4.0/24";
    address = "10.3.4.168/24";
  };
  wg0 = {
    address = "173.211.12.43/32"; # Hoppy's static public IPv4 for the tower (otium ADR §15)
    peer = {
      publicKey = "MjWAUNSs9Ko1hu3+7/UN+5vrm5jqLrJNYD0CZ088Nyo=";
      endpoint = "173.211.12.67:51820";
    };
  };
}
