# Host override file for ai-hub (system): mini-PC, x86_64, headless,
# SSH-first. The services are in hub.nix.
{ inputs, ... }:

{
  _class = "nixos";

  imports = [
    ./hub.nix
    ./hardware-configuration.nix
    inputs.disko.nixosModules.disko
    ./disko.nix
  ];

  # CPU microcode and NIC firmware.
  hardware.enableRedistributableFirmware = true;

  # This node's tailnet address (stable per node; docs/ai-hub.md step 9).
  clb.aiHub.tailnetIp = "100.75.137.72";

  # Set at install time. Read the NixOS release notes before changing.
  system.stateVersion = "26.05";
}
