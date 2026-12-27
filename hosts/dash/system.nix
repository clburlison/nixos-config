{ inputs, modulesPath, ... }:

{
  _class = "nixos";

  imports = [
    (modulesPath + "/virtualisation/proxmox-image.nix")
    inputs.homelab-config.nixosModules.dash
  ];

  proxmoxLXC.enable = false;
  virtualisation.docker.enable = false;
  virtualisation.diskSize = 12288;
  proxmox.cloudInit.enable = false;
  boot.loader.grub.enable = true;
  networking.useDHCP = true;
}
