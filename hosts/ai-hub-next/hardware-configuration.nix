# TEMPORARY PLACEHOLDER. Replace with the output of
#   nixos-generate-config --root /mnt --no-filesystems --show-hardware-config
# on the mini-PC (docs/ai-hub-migration.md, B3). disko.nix defines the
# filesystems.
{ lib, ... }:

{
  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
