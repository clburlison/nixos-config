{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (pkgs.stdenv) isDarwin;
  claudeMem = pkgs.claude-mem;
  cfg = config.clb.claudeMem;

  # The hosted server's MCP endpoint and read/write key. Claude Code runs the
  # helper at each connect, so the key stays out of the store and
  # ~/.claude.json. Darwin reads op-agents' keychain cache; Linux reads
  # apiKeyFile, e.g. from the system's op-agents secrets.
  readKey =
    if isDarwin then
      config.clb.opAgents.secrets.claude-mem-api-key.readCommand
    else
      "cat ${lib.escapeShellArg cfg.apiKeyFile} 2>/dev/null";
  mcpHeaders = pkgs.writeShellScript "claude-mem-mcp-headers" ''
    key="$(${readKey})" && [ -n "$key" ] || exit 1
    ${pkgs.jq}/bin/jq -n --arg key "$key" '{Authorization: ("Bearer " + $key)}'
  '';
  hasKey = isDarwin || cfg.apiKeyFile != null;
  # Keep this list aligned with the claude-mem slash commands you use.
  # The plugin prefix is implicit here; e.g. "mem-search" is
  # "claude-mem:mem-search".
  enabledClaudeMemSkills = [
    "how-it-works"
    "mem-search"
    "pathfinder"
    "smart-explore"
    "what-the"
  ];
  claudeMemPlugin = pkgs.runCommand "claude-mem-plugin" { } ''
    mkdir -p "$out"
    cp -R ${claudeMem.pluginRoot}/. "$out/"
    chmod -R u+w "$out"
    rm "$out/node_modules"
    ln -s ${claudeMem}/share/claude-mem/node_modules "$out/node_modules"
    ${lib.concatMapStringsSep "\n" (name: ''
      skill="$out/skills/${lib.escapeShellArg name}"
      if [ ! -d "$skill" ]; then
        echo "Unknown enabled claude-mem skill: ${lib.escapeShellArg name}" >&2
        exit 1
      fi
    '') enabledClaudeMemSkills}
    for skill in "$out"/skills/*; do
      [ -d "$skill" ] || continue
      skill_name="''${skill##*/}"
      case "$skill_name" in
        ${lib.concatMapStringsSep "|" lib.escapeShellArg enabledClaudeMemSkills}) ;;
        *) rm -rf "$skill" ;;
      esac
    done
    ${lib.optionalString hasKey ''
      # Hosted server mode: file-context returns {} without doing any work,
      # but its node->bun launch on every Read/Bash/Grep/Glob can stall past
      # the 15s hook timeout under load ("didn't answer in time").
      hooks="$out/hooks/hooks.json"
      ${pkgs.jq}/bin/jq -e '[.hooks.PreToolUse[]?.hooks[]? | select((.args // []) | index("file-context"))] | length > 0' "$hooks" >/dev/null \
        || { echo "claude-mem-plugin: no file-context PreToolUse hook in $hooks" >&2; exit 1; }
      ${pkgs.jq}/bin/jq '
        .hooks.PreToolUse |= map(.hooks |= map(select((.args // []) | index("file-context") | not)) | select(.hooks | length > 0))
        | if (.hooks.PreToolUse | length) == 0 then del(.hooks.PreToolUse) else . end
      ' "$hooks" > "$hooks.tmp"
      mv "$hooks.tmp" "$hooks"
    ''}
  '';
  memorySkills = [
    "mem-search"
    "smart-explore"
  ];
  museHook = event: matcher: timeout: {
    inherit matcher;
    hooks = [
      {
        type = "command";
        command = "${claudeMem}/bin/claude-mem hook muse-code ${event}";
        inherit timeout;
      }
    ];
  };
  # Upstream's Muse events, using the Nix launcher. Hosted mode skips worker start.
  museHooks = {
    SessionStart = [ (museHook "context" "*" 60) ];
    UserPromptSubmit = [ (museHook "session-init" "*" 15) ];
    PreToolUse = [ (museHook "file-context" "^read_file$" 15) ];
    PostToolUse = [ (museHook "observation" "*" 120) ];
    PostToolUseFailure = [ (museHook "observation" "*" 120) ];
    Stop = [ (museHook "summarize" "*" 120) ];
    SubagentStart = [ (museHook "subagent-context" "*" 20) ];
    SubagentStop = [ (museHook "subagent-stop" "*" 30) ];
    SessionEnd = [ (museHook "session-end" "*" 30) ];
  };
  # Agents launched outside a login shell (e.g. T3 Code's launchd service)
  # don't get session variables, so hooks and the worker they spawn read
  # these from settings.json instead. The legacy SERVER_BETA_* keys are
  # fallbacks for the primary ones; pin them to match, without a second copy
  # of the key.
  serverSettings =
    let
      env = config.home.sessionVariables;
    in
    lib.getAttrs [
      "CLAUDE_MEM_RUNTIME"
      "CLAUDE_MEM_SERVER_URL"
      "CLAUDE_MEM_SERVER_PROJECT_ID"
    ] env
    // {
      CLAUDE_MEM_SERVER_BETA_URL = env.CLAUDE_MEM_SERVER_URL;
      CLAUDE_MEM_SERVER_BETA_PROJECT_ID = env.CLAUDE_MEM_SERVER_PROJECT_ID;
      CLAUDE_MEM_SERVER_BETA_API_KEY = "";
      # Never lazy-spawn a local worker when hosted server mode is configured;
      # transient server blips otherwise start a local worker that fails local
      # Claude OAuth checks and writes stale outage markers.
      CLAUDE_MEM_WORKER_AUTOSTART = "false";
    };

  # For activation, which may run before op-agents-load fills the keychain
  # cache: falls back to reading 1Password directly.
  activationReadKey =
    if isDarwin then
      ''
        ${config.clb.opAgents.readToken}
        read_key() {
          ${readKey} && return 0
          token="$(read_token)" || return 1
          OP_SERVICE_ACCOUNT_TOKEN="$token" ${pkgs._1password-cli}/bin/op read --no-newline \
            ${lib.escapeShellArg config.clb.opAgents.secrets.claude-mem-api-key.reference} 2>/dev/null
        }
      ''
    else
      ''
        read_key() {
          ${readKey}
        }
      '';

  # Codex with the hub (cliproxyapi.nix), Obot vMCPs, keymaps, and
  # claude-mem's inline hooks/MCP, in one wrapper: claude-mem-codex's script
  # with the env and flags added after its shebang. Config.toml, hooks.json,
  # project trusts, and login state stay writable. The stock codex has none
  # of this.
  codexHubSetup = pkgs.writeText "codex-hub-setup" ''
    ${config.clb.cliproxyapi.codexEnv}
    ${config.clb.obot.codexEnv}
    set -- \
      -c 'tui.keymap.composer.submit=["enter"]' \
      -c 'tui.keymap.editor.insert_newline=["shift-enter"]' \
      -c 'mcp_servers.claude-mem.default_tools_approval_mode="approve"' \
      "$@"
  '';
  codexHub = pkgs.runCommand "codex-hub" { } ''
    codex=${claudeMem}/bin/claude-mem-codex
    fail() { echo "codex-hub: $*" >&2; exit 1; }
    head -n 1 "$codex" | grep -q '^#!' || fail "$codex is not a script"
    [ "$(grep -c '^exec ' "$codex")" = 1 ] || fail "expected one exec line in $codex"
    mkdir -p $out/bin
    {
      head -n 1 "$codex"
      cat ${codexHubSetup}
      tail -n +2 "$codex"
    } > $out/bin/codex-hub
    chmod +x $out/bin/codex-hub
  '';

  # The stock Claude Code binary, unwrapped. nixpkgs' wrapper env goes in
  # home.sessionVariables instead, and the Nix plugins load only through
  # claude-hub.
  stockClaude =
    let
      base = config.programs.claude-code.package;
    in
    pkgs.runCommand "claude-code-stock" { inherit (base) meta; } ''
      [ -x ${base}/bin/.claude-wrapped ] || {
        echo "claude-code-stock: no ${base}/bin/.claude-wrapped" >&2
        exit 1
      }
      mkdir -p $out/bin
      ln -s ${base}/bin/.claude-wrapped $out/bin/claude
    '';

  # Claude Code for claude-hub (cliproxyapi.nix), in one wrapper: nixpkgs'
  # wrapper (env, PATH) with Home Manager's --plugin-dir flags added to its
  # exec line. Each step checks the scripts' shape, so a format change
  # fails the build.
  claudeCode =
    let
      hm = config.programs.claude-code.finalPackage;
      base = config.programs.claude-code.package;
    in
    pkgs.runCommand "claude-code-merged" { inherit (base) meta; } ''
      hm=${hm}/bin/claude
      base=${base}/bin/claude
      fail() { echo "claude-code-merged: $*" >&2; exit 1; }
      [ "$(readlink -f ${hm}/bin/.claude-wrapped)" = "$(readlink -f "$base")" ] \
        || fail "$hm does not wrap $base"
      [ "$(grep -c '^exec ' "$hm")" = 1 ] && [ "$(grep -c '^exec ' "$base")" = 1 ] \
        || fail "expected one exec line in each wrapper"
      args="$(sed -nE 's|^exec -a "\$0" "[^"]*/bin/\.claude-wrapped" (.*) "\$@"$|\1|p' "$hm")"
      [ -n "$args" ] || fail "no --plugin-dir flags in $hm"
      # Special in the sed replacement below.
      case "$args" in *[\|\&\\]*) fail "unsupported character in: $args" ;; esac
      mkdir -p $out/bin
      sed -E '/^exec /s|"\$@"[[:space:]]*$|'"$args"' "$@"|' "$base" > $out/bin/claude
      grep -qF -- "$args \"\$@\"" $out/bin/claude || fail "could not add the flags"
      chmod +x $out/bin/claude
    '';
in
{
  _class = "homeManager";

  options.clb.claudeCode.package = lib.mkOption {
    type = lib.types.package;
    readOnly = true;
    internal = true;
    description = "Claude Code with its plugins and nixpkgs' env, in one wrapper, for claude-hub.";
  };

  options.clb.claudeMem.apiKeyFile = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    description = ''
      Linux only: file holding the hosted server's read/write key, for the
      hooks (settings.json) and the MCP server. Unset, Linux gets no MCP
      server and settings.json keeps whatever key it has. Darwin uses
      op-agents.
    '';
  };

  config = {
    clb.claudeCode.package = claudeCode;

    home.packages = [
      # Wins `bin/claude` over Home Manager's plugin wrapper.
      (lib.hiPrio stockClaude)
      claudeMem
      pkgs.codex
      codexHub
    ]
    # Claude Code's sandbox needs these on Linux; nixpkgs' wrapper added
    # them to its PATH.
    ++ lib.optionals pkgs.stdenv.isLinux [
      pkgs.bubblewrap
      pkgs.socat
    ];

    # Env overrides settings.json, but only reaches agents started from a login
    # shell, so server settings are also merged into settings.json
    # (claudeMemServerSettings below).
    # Run local on purpose: hide the cmem.ai Pro trial welcome hint.
    home.sessionVariables = {
      # nixpkgs' claude-code wrapper env, for the stock claude.
      DISABLE_AUTOUPDATER = "1";
      FORCE_AUTOUPDATE_PLUGINS = "1";
      DISABLE_INSTALLATION_CHECKS = "1";
      USE_BUILTIN_RIPGREP = "0";
      CLAUDE_CODE_CERT_STORE = "system";
    }
    // lib.optionalAttrs isDarwin {
      # Claude Code reads the keychain but not its roots; use Nix's certs.
      NODE_EXTRA_CA_CERTS = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
    }
    // {
      # Claude MIM owns persistent memory for Claude Code.
      CLAUDE_CODE_DISABLE_AUTO_MEMORY = "1";
      CLAUDE_MEM_WELCOME_HINT_ENABLED = "false";
      # Keep the context injected for the model, hide the noisy terminal copy.
      CLAUDE_MEM_CONTEXT_SHOW_TERMINAL_OUTPUT = "false";
      # Key projects by git remote slug so worktrees share the parent project.
      CLAUDE_MEM_PROJECT_NAME_SOURCE = "git-remote";
      # Worker snapshots the SQLite store to ~/.claude-mem/backups (daily, keep 7).
      CLAUDE_MEM_BACKUP_ENABLED = "true";
      # Hooks send to the hosted server on ai-hub (docs/ai-hub.md
      # step 13). The API key is a secret, so activation writes it into
      # settings.json from op-agents (claudeMemServerSettings below). Without
      # it, the worker falls back to local SQLite.
      CLAUDE_MEM_RUNTIME = "server";
      # The LAN name: hosts are on the home LAN. ai-hub overrides this
      # with loopback and clb-work with its failover proxy (hosts/*/home.nix).
      CLAUDE_MEM_SERVER_URL = lib.mkDefault "http://ai-hub.home.clb.ai:37877";
      CLAUDE_MEM_SERVER_PROJECT_ID = "3bee384a-652b-4947-bd36-027c429b4589";
    };

    # Merge the server settings and the API key into the mutable
    # settings.json, keeping everything else. A key that can't be read keeps
    # the current one. Stop a running worker on change so the next hook starts
    # one that reads them.
    home.activation.claudeMemServerSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      dataDir="${config.home.homeDirectory}/.claude-mem"
      settings="$dataDir/settings.json"

      ${pkgs.coreutils}/bin/install -d -m 700 "$dataDir"
      if [ ! -e "$settings" ]; then
        printf '{}\n' > "$settings"
      fi
      key=""
      ${lib.optionalString hasKey ''
        ${activationReadKey}
        if ! key="$(read_key)" || [ -z "$key" ]; then
          key=""
          warnEcho "claude-mem: can't read the server API key; keeping the current one (${config.clb.opAgents.tokenFix})"
        fi
      ''}
      tmp="$(${pkgs.coreutils}/bin/mktemp "$dataDir/settings.json.XXXXXX")"
      ${pkgs.jq}/bin/jq --argjson server ${lib.escapeShellArg (builtins.toJSON serverSettings)} \
        --arg key "$key" \
        '. + $server + (if $key == "" then {} else {CLAUDE_MEM_SERVER_API_KEY: $key} end)' \
        "$settings" > "$tmp"
      unset key
      if ${pkgs.diffutils}/bin/cmp -s "$tmp" "$settings"; then
        ${pkgs.coreutils}/bin/rm -f "$tmp"
      else
        ${pkgs.coreutils}/bin/chmod 600 "$tmp"
        ${pkgs.coreutils}/bin/mv "$tmp" "$settings"
        if [ -e "$dataDir/worker.pid" ]; then
          ${claudeMem}/bin/claude-mem stop || true
        fi
      fi
    '';

    home.activation.claudeMemMuse = lib.mkIf config.clb.museCode.enable (
      lib.hm.dag.entryAfter [ "museCodeEndpoint" ] ''
        settings=${lib.escapeShellArg "${config.xdg.configHome}/muse/settings.json"}
        ${pkgs.coreutils}/bin/install -d -m 700 "''${settings%/*}"
        input="$settings"
        if [ ! -e "$input" ]; then input=/dev/null; fi
        tmp="$(${pkgs.coreutils}/bin/mktemp "$settings.XXXXXX")"
        if ! ${pkgs.jq}/bin/jq -s \
          --argjson hooks ${lib.escapeShellArg (builtins.toJSON museHooks)} \
          --arg command ${lib.escapeShellArg "${claudeMem}/bin/claude-mem-mcp"} \
          --arg owned ${lib.escapeShellArg ''^(/nix/store/[^/]+-claude-mem-[^/]+/bin/claude-mem|"[^"]*/bun" "[^"]*/scripts/worker-service\.cjs") (start|hook muse-code (context|session-init|file-context|observation|summarize|subagent-context|subagent-stop|session-end))$''} \
          '
            def remove_owned:
              map(if (.hooks | type) == "array" then
                .hooks as $original
                | .hooks |= map(select((.type == "command" and (.command // "" | test($owned))) | not))
                | select((.hooks | length) > 0 or ($original | length) == 0)
              else . end);
            if length == 0 then {schema_version: 1}
            elif length == 1 and (.[0] | type) == "object" then .[0]
            else error("expected one Muse settings object") end
            | reduce ($hooks | to_entries[]) as $entry (.;
                .hooks[$entry.key] |= ((. // [])
                  | if type == "array" then remove_owned + $entry.value
                    else error("expected a Muse hook array for " + $entry.key) end))
            | .mcpServers["claude-mem"] = {type: "stdio", command: $command}
          ' "$input" > "$tmp"; then
          ${pkgs.coreutils}/bin/rm -f "$tmp"
          exit 1
        fi
        if ${pkgs.diffutils}/bin/cmp -s "$tmp" "$settings"; then
          ${pkgs.coreutils}/bin/rm -f "$tmp"
        else
          ${pkgs.coreutils}/bin/mv "$tmp" "$settings"
        fi
      ''
    );

    clb.opAgents.secrets = lib.mkIf isDarwin {
      claude-mem-api-key.reference = "op://Agents/km6jcvd4csynqybiycznsd4tly/credential";
    };

    programs.claude-code = {
      enable = true;
      plugins = [ claudeMemPlugin ];
      # Leave settings empty: existing mutable settings.json remains its owner.
    };

    # Search and memory tools from the hosted server (ai-hub-mcp.nix).
    clb.aiHub.claudeMcpServers = lib.mkIf hasKey {
      claude-mem = {
        type = "http";
        url = "${config.home.sessionVariables.CLAUDE_MEM_SERVER_URL}/v1/mcp";
        headersHelper = "${mcpHeaders}";
      };
    };

    # Drop the hand-added user-scope entry (`claude mcp add`) the server above
    # replaces, so the tools don't load twice.
    home.activation.claudeMemMcpMigrate = lib.mkIf hasKey (
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        if ${pkgs.jq}/bin/jq -e '.mcpServers["claude-mem"]' \
          "${config.home.homeDirectory}/.claude.json" >/dev/null 2>&1; then
          run ${pkgs.claude-code}/bin/claude mcp remove --scope user claude-mem || true
        fi
      ''
    );

    home.file = lib.listToAttrs (
      lib.concatMap (name: [
        {
          name = ".codex/skills/${name}";
          value.source = "${claudeMem.pluginRoot}/skills/${name}";
        }
      ]) memorySkills
    );
  };
}
