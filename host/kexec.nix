# The installer the tower kexecs into to be reinstalled: nixos-images' kexec installer plus Hoppy's wg0,
# so SSH on the public address survives the switch. Its run script carries wg0's key over from the running system.
{ lib, pkgs, config, nixos-images, ... }:
let
  cfg = import ./cfg.nix;
in
{
  imports = [ ./wg0.nix ];

  services.openssh.ports = [ 22 cfg.ssh.port ];
  # Reason: with no key carried over (a kexec from a box without wg0) the installer still boots, on the LAN only
  systemd.services.wg-quick-wg0.unitConfig.ConditionPathExists = "/etc/wireguard/wg0.key";

  boot.initrd.systemd.services.restore-state-from-initrd.script = lib.mkAfter ''
    if [[ -s wireguard/wg0.key ]]; then
      mkdir -m 700 -p /sysroot/etc/wireguard
      install -m 400 wireguard/wg0.key /sysroot/etc/wireguard/
    fi
  '';

  # Reason: upstream's run packs SSH keys and routes into an extra initrd; ours packs wg0's key there too
  system.build.kexecRun = lib.mkForce (pkgs.runCommand "kexec-run" { } ''
    install -D -m 0755 ${nixos-images}/nix/kexec-installer/kexec-run.sh $out
    substituteInPlace $out \
      --replace-fail 'find . | cpio' "$(cat ${./kexec-wg0.sh})
    find . | cpio" \
      --replace-fail @init@ ${config.system.build.toplevel}/init \
      --replace-fail @kernelParams@ ${lib.escapeShellArg (lib.escapeShellArgs config.boot.kernelParams)}
    ${pkgs.shellcheck}/bin/shellcheck $out
  '');
}
