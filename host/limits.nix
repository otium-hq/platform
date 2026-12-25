# What keeps CI from taking what the home needs: jobs, the containers they start and Nix builds share ci.slice,
# which gets less CPU under load and a memory ceiling; ext4's reserve on / stays for Postgres; and the Nix store and
# Docker's build cache clean up long before the disk fills.
{ config, ... }:
{
  # Reason: under load the home (system.slice, weight 100) gets five times CI's share of the CPU, and when CI runs
  # out of memory the kernel kills inside ci.slice, never in the home
  systemd.slices.ci.sliceConfig = { CPUWeight = 20; MemoryMax = "48G"; };
  systemd.services.gitlab-runner.serviceConfig.Slice = "ci.slice";
  systemd.services.nix-daemon.serviceConfig.Slice = "ci.slice";
  # Reason: a job's containers land in ci.slice too; the home's own containers opt out by name (home.nix)
  virtualisation.docker.daemon.settings.cgroup-parent = "ci.slice";

  # Reason: ext4 keeps 5% of / for this uid and for CAP_SYS_RESOURCE. With the default uid 0, root in any container
  # could take it too; this way a job that fills the disk leaves Postgres room to write
  fileSystems."/".options = [ "resuid=${toString config.ids.uids.postgres}" ];
  # Reason: dockerd and the Nix daemon have CAP_SYS_RESOURCE, so they'd still reach the reserve; their caches stay small
  nix.settings.min-free = 100 * 1024 * 1024 * 1024;
  virtualisation.docker.daemon.settings.builder.gc.defaultMaxUsedSpace = "100GB";
}
