# host: the tower's own NixOS (otium ADR §13), the machine under the product: sshd, Hoppy's wg0, Tailscale,
# docker, kvm and the GitLab runners. It also builds the kexec installer that reinstalls the tower, and the
# recovery ISO for when it can't boot.
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    disko = { url = "github:nix-community/disko/v1.13.0"; inputs.nixpkgs.follows = "nixpkgs"; };
    nixos-images = {
      url = "github:nix-community/nixos-images/nixos-26.11";
      inputs.nixos-stable.follows = "nixpkgs";
      inputs.nixos-unstable.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, disko, nixos-images, ... }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
    in
    {
      checks.x86_64-linux.wg0 = pkgs.testers.runNixOSTest ./tests/wg0.nix;
      checks.x86_64-linux.tower = pkgs.testers.runNixOSTest ./tests/tower.nix;

      nixosConfigurations.tower = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ disko.nixosModules.disko ./tower-hardware.nix ./tower.nix ];
      };

      nixosConfigurations.nixvm = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ disko.nixosModules.disko ./nixvm.nix ];
      };

      nixosConfigurations.kexec = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit nixos-images; };
        modules = [
          nixos-images.nixosModules.kexec-installer
          nixos-images.nixosModules.noninteractive
          ./kexec.nix
        ];
      };
      packages.x86_64-linux.kexec = self.nixosConfigurations.kexec.config.system.build.kexecInstallerTarball;

      nixosConfigurations.iso = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix" ./iso.nix ];
      };
      packages.x86_64-linux.iso = self.nixosConfigurations.iso.config.system.build.isoImage;
    };
}
