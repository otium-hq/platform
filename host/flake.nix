# host: the tower's own NixOS (otium ADR §13), the machine under the product: sshd, Hoppy's wg0,
# docker, kvm, the GitLab runners and the owner's home (home.nix). It also builds the recovery ISO, for when the
# tower can't boot or needs a reinstall (recovery.md).
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    disko = { url = "github:nix-community/disko/v1.13.0"; inputs.nixpkgs.follows = "nixpkgs"; };
    homecloud = { url = "gitlab:otium-hq/homecloud/9545d2bc7b5924b871899674f5eed3f2a47156a0"; inputs.nixpkgs.follows = "nixpkgs"; };
  };

  outputs = { self, nixpkgs, disko, homecloud, ... }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
    in
    {
      checks.x86_64-linux.wg0 = pkgs.testers.runNixOSTest ./tests/wg0.nix;
      checks.x86_64-linux.tower = pkgs.testers.runNixOSTest ./tests/tower.nix;
      checks.x86_64-linux.fdroid = pkgs.testers.runNixOSTest ./tests/fdroid.nix;
      checks.x86_64-linux.github-apps = pkgs.testers.runNixOSTest ./tests/github-apps.nix;
      checks.x86_64-linux.model = pkgs.testers.runNixOSTest ./tests/model.nix;
      # Reason: the home's VM mounts / with the real tower's options, which come from tower-hardware.nix and limits.nix
      checks.x86_64-linux.home = pkgs.testers.runNixOSTest (import ./tests/home.nix {
        inherit homecloud;
        rootOptions = self.nixosConfigurations.tower.config.fileSystems."/".options;
      });

      nixosConfigurations.tower = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          disko.nixosModules.disko ./tower-hardware.nix ./tower.nix ./home.nix ./model.nix homecloud.nixosModules.server
        ];
      };

      nixosConfigurations.iso = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix" ./iso.nix ];
      };
      packages.x86_64-linux.iso = self.nixosConfigurations.iso.config.system.build.isoImage;
    };
}
