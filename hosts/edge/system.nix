{ inputs, ... }:

{
  _class = "nixos";

  imports = [ inputs.homelab-config.nixosModules.edge ];

  virtualisation.docker.enable = false;
}
