# Host override file for jellyfin (system): Proxmox LXC server, x86_64.
{ inputs, ... }:

{
  _class = "nixos";

  imports = [ inputs.homelab-config.nixosModules.jellyfin ];

  # Jellyfin runs natively.
  virtualisation.docker.enable = false;

  system.stateVersion = "26.05";
}
