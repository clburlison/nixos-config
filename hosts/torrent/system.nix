# Host override file for torrent (system): Proxmox LXC server, x86_64.
{ inputs, ... }:

{
  _class = "nixos";

  imports = [ inputs.homelab-config.nixosModules.torrent ];

  # qBittorrent runs natively.
  virtualisation.docker.enable = false;

  system.stateVersion = "26.05";
}
