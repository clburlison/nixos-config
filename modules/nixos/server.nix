# NixOS configuration for server hosts.
# Servers default to Proxmox LXC containers with Docker enabled.
# Override per host in hosts/<name>/system.nix (e.g. `proxmoxLXC.enable = false;`
# for a VM or bare-metal server).
{
  config,
  lib,
  modulesPath,
  pkgs,
  ...
}:

{
  _class = "nixos";

  imports = [
    (modulesPath + "/virtualisation/proxmox-lxc.nix")
  ];

  # Keep git available on fresh clones before Home Manager is bootstrapped.
  environment.systemPackages = [ pkgs.git ];

  virtualisation.docker.enable = lib.mkDefault true;

  users.users.${config.clb.host.user} = {
    extraGroups = lib.mkIf config.virtualisation.docker.enable [ "docker" ];
    # Agents deploy to servers with the homelab key (docs/op-agents.md).
    openssh.authorizedKeys.keys = import ../../lib/homelab-ssh-keys.nix;
  };

  # The NixOS defaults plus hmac-sha2-256, the only one the Rex iPhone app
  # supports.
  services.openssh.settings.Macs = [
    "hmac-sha2-512-etm@openssh.com"
    "hmac-sha2-256-etm@openssh.com"
    "umac-128-etm@openssh.com"
    "hmac-sha2-256"
  ];

  system.stateVersion = lib.mkDefault "26.05";
}
