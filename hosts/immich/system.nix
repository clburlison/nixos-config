# Host override file for immich (system): Proxmox LXC server, x86_64.
{ inputs, ... }:

{
  _class = "nixos";

  imports = [ inputs.homelab-config.nixosModules.immich ];

  # Immich runs natively.
  virtualisation.docker.enable = false;

  system.stateVersion = "26.05";
}
