{
  description = "Clayton's nix configuration";

  inputs = {
    # Pin our primary nixpkgs repository. This is the main nixpkgs repository
    # we'll use for our configurations. Be very careful changing this because
    # it'll impact your entire system. Using "unstable" is an option.
    # Channel tarballs are smaller than GitHub's and avoid its rate limits.
    # https://channels.nixos.org
    nixpkgs.url = "https://channels.nixos.org/nixos-26.05/nixexprs.tar.zst";

    # We use the unstable nixpkgs repo for some packages.
    nixpkgs-unstable.url = "https://channels.nixos.org/nixpkgs-unstable/nixexprs.tar.zst";

    # Coding agents that release faster than the unstable channel advances.
    # master is a branch, not a channel, so it has no channel tarball.
    nixpkgs-master.url = "github:nixos/nixpkgs/master";

    # https://github.com/nix-community/home-manager/branches/all?query=release
    home-manager.url = "github:nix-community/home-manager/release-26.05";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";

    # Determinate Nix on NixOS hosts. No nixpkgs follows, per Determinate.
    determinate.url = "https://flakehub.com/f/DeterminateSystems/determinate/3";

    # NixOS secrets, encrypted to each host's SSH host key (.sops.yaml).
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Declarative disk layouts for NixOS hosts (hosts/<name>/disko.nix).
    disko = {
      url = "github:nix-community/disko/latest";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    darwin.url = "github:nix-darwin/nix-darwin/nix-darwin-26.05";
    darwin.inputs.nixpkgs.follows = "nixpkgs";

    # Install and manage Homebrew itself through nix-darwin.
    nix-homebrew.url = "github:zhaofengli/nix-homebrew";

    agent-skills.url = "github:Kyure-A/agent-skills-nix";

    matt-pocock-skills = {
      url = "github:mattpocock/skills";
      flake = false;
    };

    linear-cli-skills = {
      url = "github:schpet/linear-cli";
      flake = false;
    };

    cloudflare-security-audit-skills = {
      url = "github:cloudflare/security-audit-skill";
      flake = false;
    };

    clb-skills = {
      url = "git+ssh://git@github.com/clburlison/clb-skills";
      flake = false;
    };

    # Homelab service modules: domains, players, internal IPs (private).
    homelab-config.url = "git+ssh://git@github.com/clburlison/homelab-config";

    # AI usage analytics (private).
    ai-analytics = {
      url = "git+ssh://git@github.com/clburlison/ai-analytics";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      nixpkgs-unstable,
      home-manager,
      darwin,
      ...
    }@inputs:
    let
      inherit (nixpkgs) lib;

      # Host table: the canonical source of host identity.
      # `profile` defaults to "workstation"; set `profile = "server"` for
      # server hosts.
      hosts = {
        vm-clayton-mac = {
          system = "aarch64-darwin";
          platform = "darwin";
          user = "clburlison";
        };
        clb-work = {
          system = "aarch64-darwin";
          platform = "darwin";
          user = "clburlison";
        };
        clb-mini = {
          system = "aarch64-darwin";
          platform = "darwin";
          user = "clburlison";
        };
        ai-hub = {
          system = "x86_64-linux";
          platform = "nixos";
          user = "clburlison";
        };
        devbox = {
          system = "x86_64-linux";
          platform = "nixos";
          user = "clburlison";
        };
        dashboard = {
          system = "x86_64-linux";
          platform = "nixos";
          user = "clburlison";
          profile = "server";
        };
        badger = {
          system = "x86_64-linux";
          platform = "nixos";
          user = "clburlison";
          profile = "server";
        };
        edge = {
          system = "x86_64-linux";
          platform = "nixos";
          user = "clburlison";
          profile = "server";
        };
        gitea = {
          system = "x86_64-linux";
          platform = "nixos";
          user = "clburlison";
          profile = "server";
        };
        immich = {
          system = "x86_64-linux";
          platform = "nixos";
          user = "clburlison";
          profile = "server";
        };
        jellyfin = {
          system = "x86_64-linux";
          platform = "nixos";
          user = "clburlison";
          profile = "server";
        };
        minecraft = {
          system = "x86_64-linux";
          platform = "nixos";
          user = "clburlison";
          profile = "server";
        };
        tcg-hc = {
          system = "x86_64-linux";
          platform = "nixos";
          user = "clburlison";
          profile = "server";
        };
        torrent = {
          system = "x86_64-linux";
          platform = "nixos";
          user = "clburlison";
          profile = "server";
        };
        nixos = {
          system = "x86_64-linux";
          platform = "nixos";
          user = "clburlison";
          profile = "server";
        };
      };

      hostsFor = platform: lib.filterAttrs (_: host: host.platform == platform) hosts;

      mkSystem = import ./lib/mksystem.nix { inherit inputs; };
      mkHome = import ./lib/mkhome.nix { inherit inputs; };
    in
    {
      nixosConfigurations = lib.mapAttrs mkSystem (hostsFor "nixos");

      darwinConfigurations = lib.mapAttrs mkSystem (hostsFor "darwin");

      homeConfigurations = lib.mapAttrs' (
        name: host: lib.nameValuePair "${host.user}@${name}" (mkHome name host)
      ) hosts;
    };
}
