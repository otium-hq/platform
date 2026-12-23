# The tower's GitLab runners: shell executors with the toolset the repos' jobs call (toolset.nix). Each
# runner's glrt- token is in /etc/gitlab-runner/<name>.env; its tags and settings live on GitLab.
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
    # a fixed user keeps that state's ownership stable, where DynamicUser would not
    serviceConfig = {
      DynamicUser = lib.mkForce false;
      User = "gitlab-runner";
      Group = "gitlab-runner";
      # Reason: every job sees the owner's passwords, as on Debian: edit /etc/environment, restart the runner.
      # NixOS doesn't write that file (its PAM reads /etc/pam/environment). Its values beat the unit's own, so
      # PATH, JAVA_HOME, ANDROID_HOME and ANDROID_SDK_ROOT stay out of it
      EnvironmentFile = "/etc/environment";
    };
  };
  # Reason: the owner SSHes in as the runner to debug jobs: by key, into zsh, with the tools and env jobs get
  users.users.gitlab-runner = {
    isSystemUser = true;
    group = "gitlab-runner";
    extraGroups = [ "docker" "kvm" ];
    home = "/var/lib/gitlab-runner";
    createHome = true;
    shell = pkgs.zsh;
    openssh.authorizedKeys.keys = cfg.ssh.keys;
    packages = toolset.packages;
  };
  users.groups.gitlab-runner = { };
  programs.zsh.shellInit = ''
    if [[ $USERNAME == gitlab-runner ]]; then
      ${lib.concatStringsSep "\n  " (lib.mapAttrsToList (name: value: "export ${name}=${value}") toolset.env)}
    fi
  '';
  systemd.tmpfiles.rules = [
    "d /srv/rom 0755 gitlab-runner gitlab-runner -"
    "f /var/lib/gitlab-runner/.zshrc 0644 gitlab-runner gitlab-runner -"
  ];
  # Reason: restore.sh's files land root-owned, with their modes, before the install makes the runner.
  # tmpfiles can't hand them over: it refuses a root-owned path inside the runner's own home
  system.activationScripts.runnerRestored = {
    deps = [ "users" ];
    text = ''
      for f in /var/lib/gitlab-runner/.ssh /var/lib/gitlab-runner/.gitconfig /opt/arcnode/arcnode-ems-release.keystore; do
        if [ -e "$f" ]; then chown -R gitlab-runner:gitlab-runner "$f"; fi
      done
    '';
  };
  # Reason: uv's Pythons, Gradle's aapt2, rustup's toolchains and Playwright's Chromium are built for a standard
  # Linux loader, which NixOS lacks
  programs.nix-ld = { enable = true; libraries = toolset.ldLibraries; };
  nixpkgs.config = { allowUnfree = true; android_sdk.accept_license = true; };
}
