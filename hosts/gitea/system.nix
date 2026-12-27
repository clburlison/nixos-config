# Host override file for gitea (system): Proxmox LXC server, x86_64.
{ inputs, ... }:

{
  _class = "nixos";

  imports = [ inputs.homelab-config.nixosModules.gitea ];

  # Gitea runs natively.
  virtualisation.docker.enable = false;

  system.stateVersion = "26.05";
}
