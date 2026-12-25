# The owner's home on the tower: homecloud's services next to CI. Its module is the flake's homecloud input.
{ lib, ... }:
{
  # Reason: containers start in ci.slice by default (limits.nix), and these aren't CI's. By name, because reading the list of
  # containers in here would never end; tests/home.nix fails when one is missing
  virtualisation.oci-containers.containers = lib.genAttrs [ "ntfy" "openclaw" "paperless" "radicale" "synapse" ] (_: {
    extraOptions = [ "--cgroup-parent=system.slice" ];
  });
  # Reason: the owner starts without a backup on purpose. This file means they've had the reminder about it (homecloud's
  # server/backup-watch.sh); once there is a backup, they still hear when it stops
  systemd.tmpfiles.rules = [ "d /var/lib/otium-backup 0700 root root -" "f /var/lib/otium-backup/reminded 0600 root root -" ];
}
