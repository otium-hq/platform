# The recovery ISO, booted over the BMC's virtual media when the tower can't boot (wipe.md): upstream's minimal
# installer, plus admin's key as root's and sshd on 8922, so it answers on the LAN as well as at the console.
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
  image.baseName = lib.mkForce "tower-recovery-${config.system.nixos.label}";
}
