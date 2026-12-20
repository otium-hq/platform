# nixvm: the NixOS build and CI box that runs as a VM on the tower until the tower itself is wiped
# and runs NixOS (otium ADR §13). Started by ~/nixvm/start.sh on the tower; SSH on the tower's 127.0.0.1:2222.
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    disko = { url = "github:nix-community/disko/v1.13.0"; inputs.nixpkgs.follows = "nixpkgs"; };
  };

  outputs = { nixpkgs, disko, ... }: {
    nixosConfigurations.nixvm = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        disko.nixosModules.disko
        ./disk.nix
        ({ modulesPath, ... }: {
          imports = [ (modulesPath + "/profiles/qemu-guest.nix") ];
          boot.loader.systemd-boot.enable = true;
          boot.loader.efi.canTouchEfiVariables = true;
          networking.hostName = "nixvm";
          services.openssh = { enable = true; settings.PasswordAuthentication = false; };
          users.users.root.openssh.authorizedKeys.keys = [ "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQDG28rqEvUdc7MflyOigVTZzY9kxePErHTKtBTbSwiKGwqmS6E6MWkDS8JMI+HsmAF4j3CPwVXPqw9V2T9c/tnA5gwjiLLGYmX8nvzPIHmS8W6RI2ztBq8UKAC8ZvkFEuXQCO+uzCDw5c+5Si2DT5rG2dciQHxO+cfPtnO3nSspxghx+V3oXCq/M3u8rELTtcbSjg1O5cecLt4kTQYtSUe0mlXA4r0beJCqvW2Eg4495SNOur4J9rcKzWmTksGhLO/1xJVyMnZz25iw0Pjsxtr3mRGmiPVrd3gZUfNT9KRBD78V0xoP81XdYR0hPai4VSXiQCXGp+/HsWad2Uy3cXaV" ];
          nix.settings = {
            experimental-features = [ "nix-command" "flakes" ];
            # Reason: NixOS VM tests need kvm; nixos-test and big-parallel let nixpkgs' heavier test derivations run here
            system-features = [ "kvm" "nixos-test" "big-parallel" "benchmark" ];
          };
          nix.gc = { automatic = true; options = "--delete-older-than 14d"; };
          system.stateVersion = "26.11";
        })
      ];
    };
  };
}
