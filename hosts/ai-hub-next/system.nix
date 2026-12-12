# Host override file for ai-hub-next (system): the mini-PC that replaces
# the ai-hub VM, under a temporary name until the move is done
# (docs/ai-hub-migration.md). Same services as ai-hub (../ai-hub/hub.nix),
# and the same SSH host key, so it decrypts ai-hub's secrets.yaml.
{ inputs, ... }:

{
  _class = "nixos";

  imports = [
    ../ai-hub/hub.nix
    ./hardware-configuration.nix
    inputs.disko.nixosModules.disko
    ./disko.nix
  ];

  # CPU microcode and NIC firmware.
  hardware.enableRedistributableFirmware = true;

  # This node's tailnet address as ai-hub-next. At the identity flip it
  # becomes ai-hub's (docs/ai-hub-migration.md, E1).
  clb.aiHub.tailnetIp = "100.115.225.84";

  # Set at install time. Read the NixOS release notes before changing.
  system.stateVersion = "26.05";
}
