# CLIProxyAPI hub on ai-hub: Claude and Codex subscription logins live
# here, and every other machine points Claude Code and Codex at this one
# endpoint. Setup follows
# https://gist.github.com/t3dotgg/59a521d2ee8d70aaf90e280c175072af. See
# docs/ai-hub.md step 11.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  port = 8317;
  effortModels = import ../../lib/effort-models.nix { inherit lib; };

  # The module and package are only in nixpkgs-unstable (the package comes
  # from the overlay in lib/nixpkgs.nix). Drop the module's `meta`: its
  # manual chapter breaks the 26.05 manual build (missing redirects).
  module = import "${inputs.nixpkgs-unstable}/nixos/modules/services/misc/cliproxyapi.nix";
  moduleWithoutDocs = lib.setFunctionArgs (args: removeAttrs (module args) [ "meta" ]) (
    lib.functionArgs module
  );
in
{
  imports = [ moduleWithoutDocs ];

  # Client access key, management panel key, and the OpenRouter upstream
  # key (openrouter.ai/keys) for the models below. The service reads them
  # through LoadCredential and writes them into its generated config.yaml.
  clb.opAgents.secrets = {
    # Readable by the host user: Claude Code and Codex on this host use it
    # (modules/common/programs/cliproxyapi.nix).
    cliproxyapi-api-key = {
      reference = "op://Agents/nqeqx4nfgr7hqagnxggmjwqq54/credential";
      owner = config.clb.host.user;
      services = [ "cliproxyapi" ];
    };
    cliproxyapi-clb-mini-key = {
      reference = "op://Agents/6ruvdg4nbbpaorev25sr24msi4/credential";
      services = [ "cliproxyapi" ];
    };
    cliproxyapi-clb-work-key = {
      reference = "op://Agents/dm3ellb7bi2hiohwllegqknlei/credential";
      services = [ "cliproxyapi" ];
    };
    cliproxyapi-devbox-key = {
      reference = "op://Agents/oznsh5skngt2wqoezgk6gprrwa/credential";
      services = [ "cliproxyapi" ];
    };
    cliproxyapi-management-key = {
      reference = "op://Agents/lkor5qdk4b5nx6yxsyv6dylnzu/password";
      services = [ "cliproxyapi" ];
    };
    cliproxyapi-openrouter-key = {
      reference = "op://Agents/2mwj5f4tks4pars5j3icauba5i/credential";
      services = [ "cliproxyapi" ];
    };
  };

  services.cliproxyapi = {
    enable = true;
    # Direct access from the LAN and the tailnet (plain HTTP), like t3-serve.
    openFirewall = true;
    settings = {
      config-version = 8;
      server = {
        # All interfaces: the LAN address and the tailnet address.
        host = "";
        inherit port;
      };
      management = {
        # The panel at /management.html, from other machines.
        allow-remote = true;
        secret-key._secret = config.clb.opAgents.secrets.cliproxyapi-management-key.path;
      };
      access.api-keys = map (name: { _secret = config.clb.opAgents.secrets.${name}.path; }) [
        "cliproxyapi-api-key"
        "cliproxyapi-clb-mini-key"
        "cliproxyapi-clb-work-key"
        "cliproxyapi-devbox-key"
      ];
      # OpenRouter as an upstream: clients use the aliases with the hub's
      # access key, and the hub sends the OpenRouter key. Only listed models
      # are exposed. pi uses them (modules/common/programs/cliproxyapi.nix);
      # Codex does not list them.
      # v8 layout: providers go under the top-level `api-keys` map, with
      # `keys` per group. At the root, the legacy layout ignores `keys`.
      api-keys.openai-compatibility = [
        {
          name = "openrouter";
          base-url = "https://openrouter.ai/api/v1";
          keys = [ { api-key._secret = config.clb.opAgents.secrets.cliproxyapi-openrouter-key.path; } ];
          models = [
            {
              name = "moonshotai/kimi-k3.1-pro";
              alias = "kimi-k3.1-pro";
            }
            {
              name = "deepseek/deepseek-v4.1-flash";
              alias = "deepseek-v4.1-flash";
            }
            {
              name = "z-ai/glm-5.3";
              alias = "glm-5.3";
            }
          ];
        }
      ];
      # Per-request usage records for CPA Usage Keeper
      # (cpa-usage-keeper.nix), which pulls them from the hub's queue. Keep
      # them the maximum hour, so a Keeper restart loses nothing.
      observability.usage = {
        usage-statistics-enabled = true;
        redis-usage-queue-retention-seconds = 3600;
      };
      # One model per reasoning effort (lib/effort-models.nix) for the
      # Antigravity account, for agy's Thinking Level and other
      # clients with no effort setting. An alias selects the upstream model;
      # a payload rule on the alias sets its effort, replacing the client's.
      # Antigravity payload paths are relative to its `request` wrapper.
      oauth.model-alias = effortModels.aliases;
      oauth.excluded-models = effortModels.excluded;
      requests.payload = effortModels.payload;
      upstream.claude = {
        # Scope Claude quota cooldowns to the requested model so a Fable-only
        # 429 cools just Fable instead of the whole credential.
        model-level-cooling = true;
      };
      routing = {
        # Spend the account whose weekly window resets first, so quota is
        # not lost at its reset (patch in packages/cliproxyapi.nix). Only
        # new sessions follow the ranking; Fable-only 429s still cool just
        # Fable on that account, so Fable moves on and Opus stays.
        strategy = "soonest-reset";
        # Keep a session on one account so its prompt cache is reused.
        session-affinity = true;
        session-affinity-ttl = "1h";
        retry = {
          request-retry = 3;
          max-retry-interval = 30;
        };
      };
    };
  };

  # The Codex accounts approved for Daybreak Blue, by the start of their file
  # name in /var/lib/cliproxyapi: only these serve Blue requests (patch in
  # packages/cliproxyapi.nix). Add an account here once OpenAI approves it.
  systemd.services.cliproxyapi.environment.CLIPROXYAPI_DAYBREAK_ACCOUNTS = "codex-824e95c3";

  # The hub over HTTPS on the tailnet, at
  # https://ai-hub.mermaid-agama.ts.net:8443, for agy on Macs: it rejects a
  # remote plain-http gateway. Tailscale Serve terminates TLS with the
  # ts.net cert; its :443 belongs to t3-serve (home.nix), which adds its
  # own port and leaves this one alone.
  systemd.services.cliproxyapi-tailscale-serve = {
    description = "Serve CLIProxyAPI over HTTPS on the tailnet";
    after = [
      "tailscaled.service"
      "cliproxyapi.service"
    ];
    wants = [ "tailscaled.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.tailscale}/bin/tailscale serve --bg --https=8443 http://127.0.0.1:${toString port}";
      # tailscaled may still be connecting at boot.
      Restart = "on-failure";
      RestartSec = 30;
    };
  };

  # `sudo cliproxyapi-login -claude-login` (and `-codex-login` or
  # `-codex-device-login`): account logins as the service user, saved to
  # the service's auth dir. The running service picks new accounts up
  # without a restart.
  environment.systemPackages = [
    (pkgs.writeShellScriptBin "cliproxyapi-login" ''
      cd /var/lib/cliproxyapi
      exec ${pkgs.util-linux}/bin/runuser -u cliproxyapi -- \
        ${pkgs.cliproxyapi}/bin/cliproxyapi -config /var/lib/cliproxyapi/config.yaml -no-browser "$@"
    '')
  ];
}
