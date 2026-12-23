# nixvm: the NixOS build box for a tower that doesn't run NixOS itself, as a VM on it (otium ADR §13).
# Started by ~/nixvm/start.sh on the tower; SSH on the tower's 127.0.0.1:2222. It carries the runner
# toolset, so each repo's CI is proven on NixOS before the tower switches to it.
{ modulesPath, pkgs, ... }:
let
  toolset = import ./toolset.nix pkgs;
in
{
  imports = [ (modulesPath + "/profiles/qemu-guest.nix") ./nixvm-disk.nix ];
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  networking.hostName = "nixvm";
  services.openssh = { enable = true; settings.PasswordAuthentication = false; };
  users.users.root.openssh.authorizedKeys.keys = [ "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQDG28rqEvUdc7MflyOigVTZzY9kxePErHTKtBTbSwiKGwqmS6E6MWkDS8JMI+HsmAF4j3CPwVXPqw9V2T9c/tnA5gwjiLLGYmX8nvzPIHmS8W6RI2ztBq8UKAC8ZvkFEuXQCO+uzCDw5c+5Si2DT5rG2dciQHxO+cfPtnO3nSspxghx+V3oXCq/M3u8rELTtcbSjg1O5cecLt4kTQYtSUe0mlXA4r0beJCqvW2Eg4495SNOur4J9rcKzWmTksGhLO/1xJVyMnZz25iw0Pjsxtr3mRGmiPVrd3gZUfNT9KRBD78V0xoP81XdYR0hPai4VSXiQCXGp+/HsWad2Uy3cXaV" ];
  # Reason: runs each repo's CI commands the way the runner user will on the tower
  users.users.ci = { isNormalUser = true; extraGroups = [ "docker" "kvm" ]; };
  environment.systemPackages = toolset.packages;
  environment.variables = toolset.env;
  virtualisation.docker.enable = true;
  # Reason: the tower's image store, so the proof sees what its jobs will
  virtualisation.docker.daemon.settings.features.containerd-snapshotter = false;
  programs.nix-ld = { enable = true; libraries = toolset.ldLibraries; };
  nixpkgs.config = { allowUnfree = true; android_sdk.accept_license = true; };
  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    # Reason: NixOS VM tests need kvm; nixos-test and big-parallel let nixpkgs' heavier test derivations run here
    system-features = [ "kvm" "nixos-test" "big-parallel" "benchmark" ];
  };
  nix.gc = { automatic = true; options = "--delete-older-than 14d"; };
  system.stateVersion = "26.11";
}
