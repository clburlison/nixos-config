# *-hub wrappers (claude-hub, codex-hub, muse-hub, pi-hub; agy-hub in
# antigravity.nix) route Claude Code, Codex, Muse Code, and pi through the
# CLIProxyAPI hub on ai-hub (docs/ai-hub.md step 11), on every host. The
# stock commands (claude, codex, pi) keep the provider's behavior. Both use
# the usual config dirs (~/.claude, ~/.codex, ~/.config/muse, ~/.pi). The
# access key is a secret, so it stays out of Nix: the wrappers read it at
# each run.
# Darwin reads op-agents' keychain cache of the Agents vault item; Linux
# reads apiKeyFile, e.g. from the system's op-agents secrets. Without the
# key, a *-hub wrapper runs its stock command unchanged.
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

  # Native OpenTelemetry for claude-hub, codex-hub, and agy-hub
  # (docs/ai-hub.md step 14). These snippets go inside each wrapper's
  # has-a-key branch and are empty when off, so the wrappers don't change.
  otel = cfg.otel;
  otelResource = "host.name=${config.clb.host.name},hub.host=${config.clb.host.name}";

  # Ambient settings could redirect a signal (per-signal endpoints and
  # headers) or opt into prompt and tool content (OTEL_LOG_*), so drop them
  # all before setting ours.
  otelClear = ''unset "''${!OTEL_@}" "''${!ANT_OTEL_@}" "''${!ANTIGRAVITY_OTEL_@}"'';

  # Claude gives ~/.claude/settings.json precedence over the environment.
  # Pin content flags and each signal in the CLI settings as well. Managed
  # policy and an explicit caller --settings still belong to the caller.
  claudeOtelEnv = {
    CLAUDE_CODE_ENABLE_TELEMETRY = "1";
    CLAUDE_CODE_ENHANCED_TELEMETRY_BETA = "1";
    CLAUDE_CODE_PROPAGATE_TRACEPARENT = "1";
    OTEL_METRICS_EXPORTER = "otlp";
    OTEL_LOGS_EXPORTER = "otlp";
    OTEL_TRACES_EXPORTER = "otlp";
    OTEL_EXPORTER_OTLP_ENDPOINT = otel.endpoint;
    OTEL_EXPORTER_OTLP_PROTOCOL = "http/protobuf";
    OTEL_RESOURCE_ATTRIBUTES = otelResource;
    OTEL_METRICS_INCLUDE_ENTRYPOINT = "true";
    OTEL_METRICS_INCLUDE_ACCOUNT_UUID = "false";
    OTEL_LOG_USER_PROMPTS = "0";
    OTEL_LOG_ASSISTANT_RESPONSES = "0";
    OTEL_LOG_TOOL_DETAILS = "0";
    OTEL_LOG_TOOL_CONTENT = "0";
    OTEL_LOG_RAW_API_BODIES = "0";
    ENABLE_BETA_TRACING_DETAILED = "0";
    OTEL_EXPORTER_OTLP_LOGS_ENDPOINT = "${otel.endpoint}/v1/logs";
    OTEL_EXPORTER_OTLP_METRICS_ENDPOINT = "${otel.endpoint}/v1/metrics";
    OTEL_EXPORTER_OTLP_TRACES_ENDPOINT = "${otel.endpoint}/v1/traces";
    OTEL_EXPORTER_OTLP_LOGS_PROTOCOL = "http/protobuf";
    OTEL_EXPORTER_OTLP_METRICS_PROTOCOL = "http/protobuf";
    OTEL_EXPORTER_OTLP_TRACES_PROTOCOL = "http/protobuf";
  };
  claudeOtelSettings = pkgs.writeText "claude-hub-otel.json" (
    builtins.toJSON { env = claudeOtelEnv; }
  );

  claudeOtel = lib.optionalString otel.enable ''
    ${otelClear}
    unset BETA_TRACING_ENDPOINT
    ${lib.concatStringsSep "\n" (
      lib.mapAttrsToList (key: value: "export ${key}=${lib.escapeShellArg value}") claudeOtelEnv
    )}
    set -- --settings ${claudeOtelSettings} "$@"
  '';

  # Codex takes the exporters as config; only the resource is env.
  codexOtel = lib.optionalString otel.enable ''
    ${otelClear}
    export OTEL_RESOURCE_ATTRIBUTES=${lib.escapeShellArg otelResource}
  '';
  codexOtelArgs =
    let
      exporter = signal: ''{otlp-http={endpoint="${otel.endpoint}/v1/${signal}",protocol="binary"}}'';
    in
    lib.concatMap
      (setting: [
        "-c"
        "otel.${setting}"
      ])
      [
        "exporter=${exporter "logs"}"
        "trace_exporter=${exporter "traces"}"
        "metrics_exporter=${exporter "metrics"}"
        "log_user_prompt=false"
        "log_agent_responses=false"
        "log_guardian_assessments=false"
        "log_sse_deltas=false"
        "tool_result.max_bytes=0"
      ];

  # agy has its own variable names, and no metrics exporter.
  agyOtel = lib.optionalString otel.enable ''
    ${otelClear}
    export ANTIGRAVITY_OTEL_ENABLED=true
    export ANTIGRAVITY_OTEL_SERVICE_NAME=antigravity
    export ANTIGRAVITY_OTEL_LOGS_EXPORTER=otlp
    export ANTIGRAVITY_OTEL_TRACES_EXPORTER=otlp
    export ANTIGRAVITY_OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf
    export ANTIGRAVITY_OTEL_EXPORTER_OTLP_ENDPOINT=${lib.escapeShellArg otel.endpoint}
    export ANTIGRAVITY_OTEL_RESOURCE_ATTRIBUTES=${lib.escapeShellArg otelResource}
  '';

  # Claude Code through the hub. The wrapper's shell runs with -e.
  claudeHubEnv = ''
    if key="$(${readKey})" && [ -n "$key" ]; then
      export ANTHROPIC_AUTH_TOKEN="$key"
      export ANTHROPIC_BASE_URL=${lib.escapeShellArg cfg.url}
      # With a custom base URL and token, Claude Code writes the prompt
      # cache with a 5-minute TTL instead of the subscription's 1 hour,
      # so every pause over 5 minutes rewrites the whole cache.
      # https://code.claude.com/docs/en/prompt-caching#choose-the-ttl-yourself
      export CLAUDE_CODE_PROMPT_CACHE_TTL=1h
    ${claudeOtel}fi
    unset key
  '';

  # Codex provider for the hub, as in the gist; the key comes from
  # CLIPROXYAPI_API_KEY instead of the config file. Codex drops Daybreak
  # selections for custom providers unless cyber_access_programs is set.
  codexArgs = [
    "-c"
    ''model_provider="cliproxyapi"''
    "-c"
    ''model_providers.cliproxyapi={name="CLIProxyAPI",base_url="${cfg.url}/v1",wire_api="responses",requires_openai_auth=false,supports_websockets=true,env_key="CLIPROXYAPI_API_KEY",capabilities={cyber_access_programs=true}}''
  ]
  ++ lib.optionals otel.enable codexOtelArgs;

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
      description = "Route the *-hub wrappers through the hub. Off, they behave like the stock commands, and pi has no hub models.";
    };
    url = lib.mkOption {
      type = lib.types.str;
      # The LAN name: hosts are on the home LAN. A roaming host overrides
      # this (hosts/clb-work/home.nix).
      default = "http://ai-hub.home.clb.ai:8317";
      description = "CLIProxyAPI base URL, without /v1.";
    };
    apiKeyReference = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Darwin only: 1Password reference to this host’s access key.";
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
    otel = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Send native OpenTelemetry from claude-hub, codex-hub, and agy-hub to
          otel.endpoint, without prompt or tool content. Applies only when the
          wrapper has the hub key. The stock commands, pi, and Muse Code send
          nothing.
        '';
      };
      endpoint = lib.mkOption {
        # Strict: it goes into shell and TOML, and telemetry must not cross
        # the network in plain HTTP.
        type = lib.types.nullOr (
          lib.types.strMatching "(https://[A-Za-z0-9.-]+|http://(127\\.[0-9]+\\.[0-9]+\\.[0-9]+|localhost|\\[::1]))(:[0-9]+)?(/[A-Za-z0-9._~-]+)*"
        );
        default = null;
        example = "http://127.0.0.1:4318";
        description = ''
          OTLP over HTTP base URL, without /v1/logs or a trailing slash.
          Loopback http or https only.
        '';
      };
    };
    agyEnv = lib.mkOption {
      type = lib.types.lines;
      readOnly = true;
      description = ''
        Shell snippet for the agy-hub wrapper in antigravity.nix: when the key
        is available, exports it, the wire protocol for agy's model gateway,
        and the otel settings. The wrapper sets the gateway URL.
      '';
    };
    codexEnv = lib.mkOption {
      type = lib.types.lines;
      readOnly = true;
      description = ''
        Shell snippet for the codex-hub wrapper in claude-mem.nix: when the key
        is available, exports it and prepends the hub provider's `-c`
        overrides to "$@".
      '';
    };
  };

  config = {
    assertions = [
      {
        assertion = !cfg.enable || !isDarwin || cfg.apiKeyReference != null;
        message = "clb.cliproxyapi.apiKeyReference must be set on Darwin.";
      }
      {
        assertion = !cfg.enable || isDarwin || cfg.apiKeyFile != null;
        message = "clb.cliproxyapi.apiKeyFile must be set on Linux.";
      }
      {
        assertion = !otel.enable || otel.endpoint != null;
        message = "clb.cliproxyapi.otel.endpoint must be set when otel.enable is on.";
      }
    ];

    # agy's enterprise model gateway. OpenAI format: through the hub's
    # Gemini format, Claude tool calls lose their ids and fail.
    clb.cliproxyapi.agyEnv = ''
      if cliproxyapi_key="$(${readKey})" && [ -n "$cliproxyapi_key" ]; then
        export AGY_LLM_GATEWAY_API_KEY="$cliproxyapi_key"
        export AGY_LLM_GATEWAY_WIRE_PROTOCOL=openai
      ${agyOtel}fi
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
        #
        # The hub's catalog is static, not the account's: it marks models
        # that support Daybreak Blue as enrollment_required and offers only
        # Standard. Offer Blue on those, for T3 Code's Cyber Access picker;
        # OpenAI still decides whether the hub's account may use it. Drop
        # this once the hub serves the account's own access programs:
        # https://github.com/router-for-me/CLIProxyAPI/pull/9383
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
                | .models |= map(select(.slug | IN($ids[]))
                    | if .available_access_programs.daybreak_availability == "enrollment_required"
                      then .available_access_programs = {
                        cyber: ["standard", "daybreak_blue"],
                        daybreak_availability: "available"
                      } else . end)
                | select(.models | length > 0)' \
              "$catalog_tmp" >"$catalog_tmp.json" 2>/dev/null; then
            mv "$catalog_tmp.json" "$catalog"
          fi
          rm -f "$catalog_tmp" "$catalog_tmp.owners" "$catalog_tmp.json"
        fi
        if [ -s "$catalog" ]; then
          set -- -c "model_catalog_json=\"$catalog\"" "$@"
        fi
      ${codexOtel}fi
    '';

    clb.opAgents.secrets = lib.mkIf (cfg.enable && isDarwin) {
      cliproxyapi-api-key.reference = cfg.apiKeyReference;
    };

    # Stock pi, plus pi-hub with the hub key as CLIPROXYAPI_API_KEY for
    # models.json. Muse Code only as muse-hub, with the hub key as
    # META_API_KEY: its endpoint pin (below) is global, so a stock `muse`
    # would reach the hub without a key. The hub needs the Muse Code client
    # endpoints (packages/cliproxyapi.nix) and a Meta login.
    home.packages = [
      pkgs.pi-coding-agent
      (pkgs.writeShellScriptBin "pi-hub" ''
        if key="$(${readKey})" && [ -n "$key" ]; then
          export CLIPROXYAPI_API_KEY="$key"
        fi
        unset key
        exec ${pkgs.pi-coding-agent}/bin/pi "$@"
      '')
      # The merged Claude Code wrapper (claude-mem.nix) with the hub env
      # added after its shebang: still one wrapper.
      (pkgs.runCommand "claude-hub" { } ''
        claude=${config.clb.claudeCode.package}/bin/claude
        head -n 1 "$claude" | grep -q '^#!' || {
          echo "claude-hub: $claude is not a script" >&2
          exit 1
        }
        mkdir -p $out/bin
        {
          head -n 1 "$claude"
          cat ${pkgs.writeText "claude-hub-env" claudeHubEnv}
          tail -n +2 "$claude"
        } > $out/bin/claude-hub
        chmod +x $out/bin/claude-hub
      '')
    ]
    ++ lib.optional museEnabled (
      pkgs.writeShellScriptBin "muse-hub" ''
        if key="$(${readKey})" && [ -n "$key" ]; then
          export META_API_KEY="$key"
        fi
        unset key
        exec ${pkgs.muse-code}/bin/muse "$@"
      ''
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
  };
}
