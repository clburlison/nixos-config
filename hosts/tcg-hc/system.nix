{ inputs, ... }:

{
  _class = "nixos";

  imports = [ inputs.homelab-config.nixosModules.tcg-hc ];

  virtualisation.docker.enable = false;
}
