# The tower's hardware: ASRock Rack X470D4U (UEFI), Ryzen 9 3950X, two Intel i210 NICs (the LAN on enp36s0),
# two NVMe drives in one LVM volume group under an ext4 root, and two RTX 3060s for model tests, which containers
# get by CDI. Only the real tower imports this; the VM test runs tower.nix alone.
{ ... }:
let
  # Reason: by-id names carry the serial, so a disk can't swap places with the other between boots
  BIG = "/dev/disk/by-id/nvme-PCIe_SSD_21042640000184"; # Phison E12, 3.6T
  SMALL = "/dev/disk/by-id/nvme-Samsung_SSD_970_EVO_Plus_1TB_S59ANM0R302982Z"; # 1T
  pv = { size = "100%"; content = { type = "lvm_pv"; vg = "pool"; }; };
in
{
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.initrd.availableKernelModules = [ "nvme" "xhci_pci" "ahci" "usbhid" "sd_mod" ];
  boot.kernelModules = [ "kvm-amd" ];
  hardware.cpu.amd.updateMicrocode = true;
  hardware.enableRedistributableFirmware = true;
  networking.useDHCP = true;

  # Reason: ROM builds outgrow 62G of RAM at their peak; swap catches the peak, swappiness keeps it a last resort
  boot.kernel.sysctl."vm.swappiness" = 10;

  # Reason: this only turns on NixOS's NVIDIA module, which also blacklists nouveau; no X server runs
  services.xserver.videoDrivers = [ "nvidia" ];
  # Reason: NVIDIA's open kernel module is their pick for Turing and newer; the 3060s are Ampere
  hardware.nvidia.open = true;
  # Reason: a container gets the GPUs with `docker run --device nvidia.com/gpu=all`; this also turns on Docker's CDI
  hardware.nvidia-container-toolkit.enable = true;

  disko.devices = {
    disk.big = {
      type = "disk";
      device = BIG;
      content = {
        type = "gpt";
        partitions = {
          ESP = {
            type = "EF00";
            size = "1G";
            content = { type = "filesystem"; format = "vfat"; mountpoint = "/boot"; mountOptions = [ "umask=0077" ]; };
          };
          inherit pv;
        };
      };
    };
    disk.small = {
      type = "disk";
      device = SMALL;
      content = { type = "gpt"; partitions = { inherit pv; }; };
    };
    lvm_vg.pool = {
      type = "lvm_vg";
      lvs = {
        swap = { size = "32G"; content = { type = "swap"; }; };
        root = { size = "100%"; content = { type = "filesystem"; format = "ext4"; mountpoint = "/"; }; };
      };
    };
  };
}
