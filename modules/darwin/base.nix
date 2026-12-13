{ config, pkgs, ... }:

{
  _class = "darwin";

  # https://github.com/NixOS/nixpkgs/pull/73966
  documentation.doc.enable = false;

  # Enable Touch ID for sudo
  security.pam.services.sudo_local.touchIdAuth = true;

  # Allow `task system` to run darwin-rebuild switch without a password.
  security.sudo.extraConfig = ''
    ${config.clb.host.user} ALL=(root) NOPASSWD: /run/current-system/sw/bin/darwin-rebuild switch --flake /Users/${config.clb.host.user}/dev/me/nixos-config\#${config.clb.host.name}
  '';

  # The user should already exist, but we need to set this up so Nix knows
  # what our home directory is (https://github.com/LnL7/nix-darwin/issues/423).
  system.primaryUser = config.clb.host.user;

  # Name the Mac after its host table entry, so `hostname` matches NIXNAME
  # on later runs.
  networking = {
    hostName = config.clb.host.name;
    computerName = config.clb.host.name;
    localHostName = config.clb.host.name;
  };

  # GUI apps (e.g. T3 Code) skip shell init, so give Node the Nix CA bundle
  # via launchd or remote MCP servers fail TLS verification.
  launchd.user.envVariables.NODE_EXTRA_CA_CERTS = config.environment.variables.NIX_SSL_CERT_FILE;

  users.users.${config.clb.host.user} = {
    home = "/Users/${config.clb.host.user}";
    shell = pkgs.fish;
  };

  # Used for backwards compatibility, please read the changelog before changing.
  # $ darwin-rebuild changelog
  system.stateVersion = 5;
}
