# What keeps CI from taking what the home needs: jobs, the containers they start and Nix builds share ci.slice,
# which has a memory ceiling while the home's memory is protected; ext4's reserve on / stays for Postgres; and the Nix store and
# Docker's build cache clean up long before the disk fills.
{ config, ... }:
{
  # Reason: builds come first on the CPU, so CI gets the same weight as the home. When CI runs out of memory the kernel
  # kills inside ci.slice, never in the home; when the whole tower runs short, the home's first 10G are the last it
  # reclaims or swaps, and a test beside CI goes first (readme, Check)
  systemd.slices.ci.sliceConfig.MemoryMax = "48G";
  systemd.slices.system.sliceConfig.MemoryLow = "10G";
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
