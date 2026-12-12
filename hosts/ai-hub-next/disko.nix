# Disk layout for the mini-PC (ai-hub-next, then ai-hub): GPT, a 1 GiB
# EFI system partition and an ext4 root on the rest. The installer
# partitions and mounts from this file (docs/ai-hub-migration.md), and
# system.nix imports it so the same file defines fileSystems. Mounts use
# partition labels (disk-main-ESP, disk-main-root), so `device` matters
# only when formatting.
{
  disko.devices.disk.main = {
    type = "disk";
    # Check with `lsblk` on the installer before formatting.
    device = "/dev/nvme0n1";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          size = "1G";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
        };
        root = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/";
          };
        };
      };
    };
  };
}
