# The recovery ISO, booted over the BMC's virtual media when the tower can't boot (wipe.md): upstream's minimal
# installer, plus admin's key as root's and sshd on 8922, so it answers at 10.3.4.168 as well as at the console.
{ lib, config, ... }:
let
  cfg = import ./cfg.nix;
in
{
  services.openssh.ports = [ 22 cfg.ssh.port ];
  # Reason: the installer's root has an empty password; only the key may open SSH
  services.openssh.settings = {
    PermitRootLogin = lib.mkForce "prohibit-password";
    PasswordAuthentication = false;
    KbdInteractiveAuthentication = false;
  };
  users.users.root.openssh.authorizedKeys.keys = cfg.ssh.keys;
  # Reason: wipe.md's fallbacks build host/'s disko scripts and system from the flake
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  # Reason: the route in from the laptop covers only 10.3.4.168, and the router's DHCP may hand this client
  # another address; the fixed one sits next to DHCP's, which still brings the gateway and DNS
  networking.networkmanager.ensureProfiles.profiles.lan = {
    connection = { id = "lan"; type = "ethernet"; };
    ethernet.mac-address = cfg.lan.mac;
    ipv4 = { method = "auto"; address1 = cfg.lan.address; };
  };
  # Reason: NetworkManager would otherwise start its own DHCP-only profile on the port before lan exists, and keep it
  networking.networkmanager.settings.main.no-auto-default = "*";
  # Reason: the console is on the BMC's own graphics; nouveau would start both RTX 3060s for nothing.
  # nixos-images' kexec installer passes the same
  boot.kernelParams = [ "nouveau.modeset=0" ];
  image.baseName = lib.mkForce "tower-recovery-${config.system.nixos.label}";
}
