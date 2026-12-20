# The tower's GitLab runners: shell executors as on Debian, with the toolset today's jobs expect. Each runner's
# glrt- token is in /etc/gitlab-runner/<name>.env (restore.sh); its tags and settings live on GitLab.
{ lib, pkgs, ... }:
let
  cfg = import ./cfg.nix;
  toolset = import ./toolset.nix pkgs;
in
{
  services.gitlab-runner = {
    enable = true;
    extraPackages = toolset.packages;
    services = lib.genAttrs cfg.runners (name: {
      executor = "shell";
      authenticationTokenConfigFile = "/etc/gitlab-runner/${name}.env";
    });
  };
  systemd.services.gitlab-runner = {
    environment = toolset.env;
    # Reason: rom's pipeline keeps multi-GB state in /srv/rom between jobs, and its boot test needs /dev/kvm;
    # a fixed user (as on Debian) keeps that state's ownership stable, where DynamicUser would not
    serviceConfig = { DynamicUser = lib.mkForce false; User = "gitlab-runner"; Group = "gitlab-runner"; };
  };
  users.users.gitlab-runner = {
    isSystemUser = true;
    group = "gitlab-runner";
    extraGroups = [ "docker" "kvm" ];
    home = "/var/lib/gitlab-runner";
  };
  users.groups.gitlab-runner = { };
  systemd.tmpfiles.rules = [ "d /srv/rom 0755 gitlab-runner gitlab-runner -" ];
  # Reason: uv's downloaded Pythons and Gradle's aapt2 are built for a standard Linux loader, which NixOS lacks
  programs.nix-ld.enable = true;
  nixpkgs.config = { allowUnfree = true; android_sdk.accept_license = true; };
}
