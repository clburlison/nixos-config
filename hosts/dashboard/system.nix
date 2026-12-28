{ inputs, ... }:

{
  _class = "nixos";

  imports = [ inputs.homelab-config.nixosModules.dash ];

  virtualisation.docker.enable = false;
}
