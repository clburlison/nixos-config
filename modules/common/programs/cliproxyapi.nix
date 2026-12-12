# Route Claude Code, Codex, Muse Code, and pi through the CLIProxyAPI hub on
# ai-hub (docs/ai-hub.md step 11), on every host. They keep their
# usual config dirs (~/.claude, ~/.codex, ~/.config/muse, ~/.pi). The access key
# is a secret, so it stays out of Nix: the wrappers read it at each run.
# Darwin reads op-agents' keychain cache of the Agents vault item; Linux
# reads apiKeyFile, e.g. from the system's op-agents secrets. A host without
# the key keeps its own Claude and Codex logins.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (pkgs.stdenv) isDarwin;
  cfg = config.clb.cliproxyapi;
  museEnabled = config.clb.museCode.enable;

  # Prints the key, or fails when there is none.
  readKey =
    if !cfg.enable then
      "false"
    else if isDarwin then
      config.clb.opAgents.secrets.cliproxyapi-api-key.readCommand
    else
      "cat ${lib.escapeShellArg cfg.apiKeyFile} 2>/dev/null";

  # Codex provider for the hub, as in the gist; the key comes from
  # CLIPROXYAPI_API_KEY instead of the config file.
  codexArgs = [
    "-c"
    ''model_provider="cliproxyapi"''
    "-c"
    ''model_providers.cliproxyapi={name="CLIProxyAPI",base_url="${cfg.url}/v1",wire_api="responses",requires_openai_auth=false,supports_websockets=true,env_key="CLIPROXYAPI_API_KEY"}''
  ];

  # Muse Code reads its endpoint from settings.json only: `--base-url`
  # makes it withhold the key, and `-c` exists only on exec and serve.
  museSettings = "${config.xdg.configHome}/muse/settings.json";
  museEndpoint = {
    base_url = "${cfg.url}/v1";
    auth = "bearer";
  };

  # pi's custom provider for the hub's OpenRouter models
  # (hosts/ai-hub/cliproxyapi.nix). Limits and USD/M-token prices from
  # https://openrouter.ai/api/v1/models; cache writes bill as input.
  piModel =
    {
      id,
      name,
      input,
      cost,
    }:
    {
      inherit id name input;
      reasoning = true;
      contextWindow = 1048576;
      maxTokens = 131072;
      cost = cost // {
        cacheWrite = cost.input;
      };
    };
  piModels = {
    "$schema" = "https://pi.dev/schemas/models.schema.json";
    providers.ai-hub = {
      name = "ai-hub";
      baseUrl = "${cfg.url}/v1";
      api = "openai-completions";
      # Exported by the pi wrapper below.
      apiKey = "$CLIPROXYAPI_API_KEY";
      models = map piModel [
        {
          id = "kimi-k3.1-pro";
          name = "Kimi K3.1 Pro";
          input = [
            "text"
            "image"
          ];
          cost = {
            input = 0.253;
            output = 8.1;
            cacheRead = 0.18;
          };
        }
        {
          id = "glm-5.3";
          name = "GLM 5.3";
          input = [ "text" ];
          cost = {
            input = 0.0697;
            output = 1.4;
            cacheRead = 0.0689;
          };
        }
        {
          id = "deepseek-v4.1-flash";
          name = "DeepSeek V4.1 Flash";
          input = [
            "text"
            "image"
          ];
          cost = {
            input = 0.05;
            output = 0.48;
            cacheRead = 0.018;
          };
        }
      ];
    };
  };

in
{
  _class = "homeManager";

  options.clb.museCode.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = ''
      Install Muse Code (`muse`) through the hub, with claude-mem hooks and
      a T3 Code provider. Off, T3's Muse provider is disabled and the hub's
      endpoint pin is dropped from ~/.config/muse/settings.json.
    '';
  };

  options.clb.cliproxyapi = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Route through the hub. Off, Claude Code, Codex, and Muse Code use their own logins, and pi has no hub models.";
    };
    url = lib.mkOption {
      type = lib.types.str;
      # The LAN name: hosts are on the home LAN. A roaming host overrides
      # this (hosts/clb-work/home.nix).
      default = "http://ai-hub.home.clb.ai:8317";
      description = "CLIProxyAPI base URL, without /v1.";
    };
    apiKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Linux only: file holding the access key. Darwin uses op-agents.";
    };
    codexProviders = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      # Not "openrouter": those models are for pi.
      default = [ "openai" ];
      description = ''
        Hub providers (the `owned_by` of /v1/models) whose models the codex
        wrapper offers. Add a provider here when the hub gets one Codex can
        use; its models then appear without listing them.
      '';
    };
    agyEnv = lib.mkOption {
      type = lib.types.lines;
      readOnly = true;
      description = ''
        Shell snippet for the agy wrapper in antigravity.nix: when the key
        is available, exports it and the wire protocol for agy's model
        gateway. The wrapper sets the gateway URL.
      '';
    };
    codexEnv = lib.mkOption {
      type = lib.types.lines;
      readOnly = true;
      description = ''
        Shell snippet for the codex wrapper in claude-mem.nix: when the key
        is available, exports it and prepends the hub provider's `-c`
        overrides to "$@".
      '';
    };
  };

  config = {
    assertions = [
      {
        assertion = !cfg.enable || isDarwin || cfg.apiKeyFile != null;
        message = "clb.cliproxyapi.apiKeyFile must be set on Linux.";
      }
    ];

    # agy's enterprise model gateway. OpenAI format: through the hub's
    # Gemini format, Claude tool calls lose their ids and fail.
    clb.cliproxyapi.agyEnv = ''
      if cliproxyapi_key="$(${readKey})" && [ -n "$cliproxyapi_key" ]; then
        export AGY_LLM_GATEWAY_API_KEY="$cliproxyapi_key"
        export AGY_LLM_GATEWAY_WIRE_PROTOCOL=openai
      fi
      unset cliproxyapi_key
    '';

    clb.cliproxyapi.codexEnv = ''
      if cliproxyapi_key="$(${readKey})" && [ -n "$cliproxyapi_key" ]; then
        export CLIPROXYAPI_API_KEY="$cliproxyapi_key"
        set -- ${lib.escapeShellArgs codexArgs} "$@"

        # A custom model provider makes Codex fall back to its bundled model
        # list, which lags (no GPT 6.1 Terra). The hub serves a live catalog
        # in Codex's format, so keep a copy fresh for an hour and hand it
        # over. It lists every provider, so keep only the models whose
        # owner (`owned_by` in the plain /v1/models list) is in
        # codexProviders; Codex can't use e.g. Claude. The catalog is
        # requested as the wrapped codex's own version, and cached per
        # version. A failed refresh keeps the last copy.
        catalog="$HOME/.cache/cliproxyapi/codex-models-${pkgs.codex.version}.json"
        if [ -z "$(${pkgs.findutils}/bin/find "$catalog" -mmin -60 2>/dev/null)" ]; then
          mkdir -p "''${catalog%/*}"
          catalog_tmp="$catalog.$$"
          hub_get() {
            ${pkgs.curl}/bin/curl -sf -m 5 -K - -o "$1" "$2" \
              <<<"header = \"Authorization: Bearer $cliproxyapi_key\""
          }
          if hub_get "$catalog_tmp" ${lib.escapeShellArg "${cfg.url}/v1/models?client_version=${pkgs.codex.version}"} \
            && hub_get "$catalog_tmp.owners" ${lib.escapeShellArg "${cfg.url}/v1/models"} \
            && ${pkgs.jq}/bin/jq -e \
              --slurpfile owned "$catalog_tmp.owners" \
              --argjson providers ${lib.escapeShellArg (builtins.toJSON cfg.codexProviders)} \
              '($owned[0].data | map(select(.owned_by | IN($providers[])) | .id)) as $ids
                | .models |= map(select(.slug | IN($ids[])))
                | select(.models | length > 0)' \
              "$catalog_tmp" >"$catalog_tmp.json" 2>/dev/null; then
            mv "$catalog_tmp.json" "$catalog"
          fi
          rm -f "$catalog_tmp" "$catalog_tmp.owners" "$catalog_tmp.json"
        fi
        if [ -s "$catalog" ]; then
          set -- -c "model_catalog_json=\"$catalog\"" "$@"
        fi
      fi
    '';

    clb.opAgents.secrets = lib.mkIf (cfg.enable && isDarwin) {
      cliproxyapi-api-key.reference = "op://Agents/CLIProxyAPI/cliproxyapi-api-key";
    };

    # Muse Code with the hub key as META_API_KEY. The hub needs the Muse
    # Code client endpoints (packages/cliproxyapi.nix) and a Meta login.
    # pi with the hub key as CLIPROXYAPI_API_KEY, for models.json.
    home.packages = [
      (pkgs.symlinkJoin {
        name = "pi-coding-agent-cliproxyapi";
        paths = [ pkgs.pi-coding-agent ];
        postBuild = ''
          rm $out/bin/pi
          cat > $out/bin/pi <<'EOF'
          #! ${pkgs.bash}/bin/bash
          if key="$(${readKey})" && [ -n "$key" ]; then
            export CLIPROXYAPI_API_KEY="$key"
          fi
          unset key
          exec -a "$0" ${pkgs.pi-coding-agent}/bin/pi "$@"
          EOF
          chmod +x $out/bin/pi
        '';
        inherit (pkgs.pi-coding-agent) meta;
      })
    ]
    ++ lib.optional museEnabled (
      pkgs.symlinkJoin {
        name = "muse-code-cliproxyapi";
        paths = [ pkgs.muse-code ];
        postBuild = ''
          rm $out/bin/muse
          cat > $out/bin/muse <<'EOF'
          #! ${pkgs.bash}/bin/bash
          if key="$(${readKey})" && [ -n "$key" ]; then
            export META_API_KEY="$key"
          fi
          unset key
          exec -a "$0" ${pkgs.muse-code}/bin/muse "$@"
          EOF
          chmod +x $out/bin/muse
        '';
        inherit (pkgs.muse-code) meta;
      }
    );

    # Pin Muse Code's endpoint to the hub in its mutable settings.json,
    # keeping everything else. Off (or Muse off), drop the pin only if it
    # is the hub's.
    home.activation.museCodeEndpoint = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      settings=${lib.escapeShellArg museSettings}
      if ${lib.boolToString (cfg.enable && museEnabled)} || [ -e "$settings" ]; then
        ${pkgs.coreutils}/bin/install -d -m 700 "''${settings%/*}"
        if [ ! -e "$settings" ]; then
          printf '{}\n' > "$settings"
        fi
        tmp="$(${pkgs.coreutils}/bin/mktemp "$settings.XXXXXX")"
        ${pkgs.jq}/bin/jq \
          --argjson enable ${lib.boolToString (cfg.enable && museEnabled)} \
          --argjson endpoint ${lib.escapeShellArg (builtins.toJSON museEndpoint)} \
          'if $enable then {schema_version: 1} + . + {endpoint_transport: $endpoint}
           elif .endpoint_transport.base_url == $endpoint.base_url then del(.endpoint_transport)
           else . end' \
          "$settings" > "$tmp"
        if ${pkgs.diffutils}/bin/cmp -s "$tmp" "$settings"; then
          ${pkgs.coreutils}/bin/rm -f "$tmp"
        else
          ${pkgs.coreutils}/bin/chmod 600 "$tmp"
          ${pkgs.coreutils}/bin/mv "$tmp" "$settings"
        fi
      fi
    '';

    # pi's own settings.json stays mutable (it saves the default model).
    home.file.".pi/agent/models.json" = lib.mkIf cfg.enable {
      text = builtins.toJSON piModels;
    };

    # programs.claude-code (claude-mem.nix) wraps this again with its plugins.
    programs.claude-code.package = pkgs.symlinkJoin {
      name = "claude-code-cliproxyapi";
      paths = [ pkgs.claude-code ];
      postBuild = ''
        rm $out/bin/claude
        cat > $out/bin/claude <<'EOF'
        #! ${pkgs.bash}/bin/bash
        # CLAUDE_NO_PROXY=1 skips the hub so the claude.ai login applies,
        # which is what loads claude.ai connectors.
        # It also drops proxy vars inherited from a proxied parent session.
        if [ "''${CLAUDE_NO_PROXY:-}" = 1 ]; then
          unset ANTHROPIC_AUTH_TOKEN ANTHROPIC_BASE_URL CLAUDE_CODE_PROMPT_CACHE_TTL
        elif key="$(${readKey})" && [ -n "$key" ]; then
          export ANTHROPIC_AUTH_TOKEN="$key"
          export ANTHROPIC_BASE_URL=${lib.escapeShellArg cfg.url}
          # With a custom base URL and token, Claude Code writes the prompt
          # cache with a 5-minute TTL instead of the subscription's 1 hour,
          # so every pause over 5 minutes rewrites the whole cache.
          # https://code.claude.com/docs/en/prompt-caching#choose-the-ttl-yourself
          export CLAUDE_CODE_PROMPT_CACHE_TTL=1h
        fi
        unset key
        exec -a "$0" ${pkgs.claude-code}/bin/claude "$@"
        EOF
        chmod +x $out/bin/claude
      '';
      inherit (pkgs.claude-code) meta;
    };
  };
}
