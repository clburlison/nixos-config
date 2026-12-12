# The ai-hub services and settings, shared by every machine that runs
# them: hosts/ai-hub/system.nix (the current ai-hub) and, while it
# replaces ai-hub, hosts/ai-hub-next/system.nix (docs/ai-hub-migration.md).
# Machine-specific settings (hardware, disks, the tailnet address) stay in
# each system.nix.
{ config, lib, ... }:

{
  _class = "nixos";

  options.clb.aiHub.tailnetIp = lib.mkOption {
    type = lib.types.str;
    description = ''
      This machine's tailnet IPv4 address (`tailscale ip -4`). Caddy and the
      claude-mem Postgres bind it (claude-mem-server.nix).
    '';
  };

  imports = [
    ./claude-mem-server.nix
    ./cliproxyapi.nix
    ./cpa-usage-keeper.nix
    ./cpa-clickhouse.nix
    ./obot.nix
  ];

  config = {
    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;

    # tailscaled starts at boot and reconnects with the node key in
    # /var/lib/tailscale. Log in once with `sudo tailscale up`
    # (docs/ai-hub.md step 9).
    # openFirewall allows the UDP port for direct connections instead of DERP
    # relays.
    services.tailscale = {
      enable = true;
      openFirewall = true;
      # Lets the host user run `tailscale serve` without sudo, for t3-serve
      # in home.nix.
      extraSetFlags = [ "--operator=${config.clb.host.user}" ];
    };

    # Direct access to t3-serve (home.nix) from the LAN and the tailnet.
    networking.firewall.allowedTCPPorts = [ 3773 ];

    # The host's one secret, the op-agents service account token
    # (docs/op-agents.md), encrypted to ai-hub's SSH host key (.sops.yaml).
    # Every other secret comes from the Agents vault through it.
    sops.defaultSopsFile = ./secrets.yaml;
    # Lingering starts the user's agent-git services at boot, before anyone
    # logs in.
    users.users.${config.clb.host.user}.linger = true;
  };
}
