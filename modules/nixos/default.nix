# NixOS platform aggregator: everything every NixOS host gets.
{
  config,
  inputs,
  pkgs,
  ...
}:

let
  user = config.clb.host.user;
in
{
  _class = "nixos";

  imports = [
    inputs.determinate.nixosModules.default
    inputs.sops-nix.nixosModules.sops
    ./op-agents.nix
    ./op-homelab.nix
  ];

  networking.hostName = config.clb.host.name;

  # Determinate Nix: its module provides nix.package and moves nix.settings
  # into /etc/nix/nix.custom.conf.
  nix.enable = true;
  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    trusted-users = [
      "root"
      user
    ];
    # Mirrors modules/darwin/nix.nix. Pre-trusting caches that project flakes
    # request via nixConfig avoids nix-direnv hanging on the trust prompt.
    extra-substituters = [ "https://nixpkgs-ruby.cachix.org" ];
    extra-trusted-public-keys = [
      "nixpkgs-ruby.cachix.org-1:vrcdi50fTolOxWCZZkw0jakOnUI1T19oYJ+PRYdK4SM="
    ];
  };

  # Weekly `task clean`. Persistent: a missed run happens on next boot.
  systemd.services.nix-clean = {
    description = "Prune Nix profiles, collect garbage, optimise store";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.runtimeShell} ${../../lib/nix-clean.sh}";
      Nice = 19;
      IOSchedulingClass = "idle";
    };
  };
  systemd.timers.nix-clean = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "Sun *-*-* 03:00:00";
      Persistent = true;
    };
  };

  # SSH key auth only (PasswordAuthentication = false), so allow passwordless
  # wheel sudo (needed for `nixos-rebuild --sudo` / `task system`).
  users.users.${user} = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    shell = pkgs.fish;
    openssh.authorizedKeys.keys = import ../../lib/ssh-keys.nix;
  };
  security.sudo.wheelNeedsPassword = false;

  # Mirrors modules/darwin/shells.nix.
  programs.fish.enable = true;

  # Runs prebuilt generic-Linux binaries that expect the FHS loader, such as
  # uv-managed Python (modules/common/programs/uv.nix) and t3.
  programs.nix-ld.enable = true;

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      # The NixOS defaults plus hmac-sha2-256, the only one the Rex iPhone app
      # supports.
      Macs = [
        "hmac-sha2-512-etm@openssh.com"
        "hmac-sha2-256-etm@openssh.com"
        "umac-128-etm@openssh.com"
        "hmac-sha2-256"
      ];
    };
  };

  time.timeZone = "America/Chicago";
  i18n.defaultLocale = "en_US.UTF-8";

  # SSH only; services.openssh opens port 22.
  networking.firewall.enable = true;
}
