# Host override file for minecraft (system): Proxmox LXC server, x86_64.
{ inputs, ... }:

{
  _class = "nixos";

  imports = [ inputs.homelab-config.nixosModules.minecraft ];

  system.stateVersion = "26.05";
}
