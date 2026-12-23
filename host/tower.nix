# The tower's own NixOS, under the product: SSH on its port by key only, Hoppy's wg0, Tailscale onto the house
# LAN, docker and kvm for CI and the home's containers, the GitLab runners, F-Droid's publish, and zsh with
# oh-my-zsh for admin and the runner. Disks and boot are in tower-hardware.nix.
{ pkgs, ... }:
let
  cfg = import ./cfg.nix;
  # The tunnel's address without its prefix length: 173.211.12.43
  address = builtins.head (builtins.split "/" cfg.wg0.address);
  bridgeRules = action: ''
    iptables -t raw ${action} PREROUTING -i docker0 -d ${address} -j ACCEPT
    iptables -t raw ${action} PREROUTING -i br-+ -d ${address} -j ACCEPT
  '';
  mssClamp = pkgs.writeText "mss-clamp.nft" ''
    # Reason: its own table, so loading it never touches Docker's, wg-quick's or fail2ban's rules;
    # the empty declare-then-delete makes a reload idempotent
    table inet mss_clamp
    delete table inet mss_clamp
    table inet mss_clamp {
      chain forward {
        type filter hook forward priority mangle; policy accept;
        # Reason: the tunnel's MTU is 1420 but Docker's bridges are 1500, so containers would ask peers for
        # segments the tunnel can't carry; rt mtu clamps the SYN's MSS to the route's MTU
        oifname "wg0" tcp flags syn tcp option maxseg size set rt mtu
      }
    }
  '';
in
{
  imports = [ ./wg0.nix ./runner.nix ./fdroid.nix ];

  networking.hostName = "tower";
  time.timeZone = "America/Chicago";

  services.openssh = {
    enable = true;
    ports = [ cfg.ssh.port ];
    settings = { PasswordAuthentication = false; KbdInteractiveAuthentication = false; PermitRootLogin = "no"; };
  };
  users.users.admin = {
    isNormalUser = true;
    extraGroups = [ "wheel" "docker" "kvm" ];
    openssh.authorizedKeys.keys = cfg.ssh.keys;
    shell = pkgs.zsh;
  };
  programs.zsh = {
    enable = true;
    ohMyZsh = { enable = true; theme = "robbyrussell"; plugins = [ "git" ]; };
    # Reason: as on the laptop, a user's secrets live in ~/.secrets.env, never in this repo
    shellInit = ''
      if [[ -f ~/.secrets.env ]]; then source ~/.secrets.env; fi
    '';
    # Reason: runs after oh-my-zsh, so each user keeps the stock theme with their emoji in front;
    # %2{..%} tells zsh the emoji takes two columns
    promptInit = ''
      case $USERNAME in
        admin) PROMPT="%2{⚡%} $PROMPT" ;;
        gitlab-runner) PROMPT="%2{🏃%}$PROMPT" ;;
      esac
    '';
  };
  environment.localBinInPath = true;
  # Reason: an empty ~/.zshrc keeps zsh's new-user wizard away and leaves the owner a file of their own
  systemd.tmpfiles.rules = [ "f /home/admin/.zshrc 0644 admin users -" ];
  # Reason: root's password is for the BMC console only; sshd takes no passwords and no root. restore.sh puts the
  # hash on /mnt before nixos-install, so it's there when NixOS creates root
  users.users.root.hashedPasswordFile = "/etc/root-password.hash";
  # Reason: admin has no password; its SSH key is the only way in
  security.sudo.wheelNeedsPassword = false;
  services.fail2ban.enable = true;

  services.tailscale = {
    enable = true;
    # Reason: the tower reaches the house LAN through the router's subnet route (tailscale up --accept-routes)
    useRoutingFeatures = "client";
  };

  virtualisation.docker = {
    enable = true;
    # Reason: unused images stay a week, so a rollback still has its old tag
    autoPrune = { enable = true; flags = [ "--all" "--filter" "until=168h" ]; };
    # Reason: today's runner uses the classic overlay2 store; Docker 29 defaults fresh installs to the containerd
    # store, where a test's first pull of an image intermittently comes back ImageNotFound
    daemon.settings.features.containerd-snapshotter = false;
  };

  # Reason: wg-quick drops packets to the tunnel's address that arrive on any other interface, our own
  # containers' included; accepting the Docker bridges ahead of its rule lets them reach this host's public sites
  networking.wg-quick.interfaces.wg0 = {
    postUp = bridgeRules "-I";
    preDown = bridgeRules "-D";
  };

  systemd.services.mss-clamp = {
    description = "Clamp TCP MSS on traffic leaving the tunnel";
    before = [ "docker.service" ];
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.nftables ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    script = "nft -f ${mssClamp}";
    preStop = "nft delete table inet mss_clamp";
  };

  environment.systemPackages = [ pkgs.git pkgs.vim pkgs.ghostty.terminfo ];

  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    # Reason: NixOS VM tests need kvm; nixos-test and big-parallel let nixpkgs' heavier test derivations run here
    system-features = [ "kvm" "nixos-test" "big-parallel" "benchmark" ];
  };
  nix.gc = { automatic = true; options = "--delete-older-than 14d"; };
  system.stateVersion = "26.11";
}
