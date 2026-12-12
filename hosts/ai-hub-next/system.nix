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

  # This node's tailnet address. ai-hub's until the mini-PC joins the
  # tailnet as ai-hub-next; then its own (docs/ai-hub-migration.md, C2).
  # Binding an address the host doesn't have yet is allowed
  # (net.ipv4.ip_nonlocal_bind in claude-mem-server.nix).
  clb.aiHub.tailnetIp = "100.75.137.72";

  # Set at install time. Read the NixOS release notes before changing.
  system.stateVersion = "26.05";
}
