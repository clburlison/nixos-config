# Builder for NixOS 1Password vault secret modules (op-agents, op-homelab).
# Each module decrypts a single sops-nix service account token, fetches every
# secret in clb.<optionName>.secrets to /run/<name>/<secret> (tmpfs) at boot
# before dependent services start, and refreshes hourly, restarting services
# whose secret changed.
{
  optionName,
  name,
  vault,
  defaultEnable,
  tokenOwner,
  exampleReference,
  exampleTemplate,
}:
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.clb.${optionName};
  dir = "/run/${name}";
  tokenSecret = "${name}-token";
  tokenFile = config.sops.secrets.${tokenSecret}.path;
  services = lib.unique (lib.concatMap (s: s.services) (lib.attrValues cfg.secrets));

  fetch = pkgs.writeShellApplication {
    name = "${name}-fetch";
    runtimeInputs = [
      pkgs._1password-cli
      pkgs.coreutils
      pkgs.diffutils
      pkgs.systemd
    ];
    text = ''
      OP_SERVICE_ACCOUNT_TOKEN="$(cat ${tokenFile})"
      export OP_SERVICE_ACCOUNT_TOKEN
      export OP_CONFIG_DIR=/run/${name}-config
      install -d -m 0700 "$OP_CONFIG_DIR"

      # At boot the network may not be up yet.
      for attempt in $(seq 1 40); do
        op whoami >/dev/null 2>&1 && break
        [ "$attempt" -eq 40 ] && { echo "op whoami failed; check ${tokenFile} and the network" >&2; exit 1; }
        sleep 15
      done

      failures=0
      restart=()
      ${lib.concatMapStrings (
        secretName:
        let
          s = cfg.secrets.${secretName};
          read =
            if s.reference != null then
              "op read --no-newline ${lib.escapeShellArg s.reference}"
            else
              "op inject --in-file ${pkgs.writeText "${name}-${secretName}.tpl" s.template}";
        in
        ''
          tmp="$(mktemp ${dir}/.${secretName}.XXXXXX)"
          if ${read} >"$tmp"; then
            chown ${s.owner}:${s.group} "$tmp"
            chmod ${s.mode} "$tmp"
            if cmp -s "$tmp" ${s.path}; then
              rm -f "$tmp"
            else
              mv -f "$tmp" ${s.path}
              restart+=(${lib.escapeShellArgs s.services})
              echo "updated ${secretName}"
            fi
          else
            rm -f "$tmp"
            echo "failed to read ${secretName}" >&2
            failures=$((failures + 1))
          fi
        ''
      ) (lib.attrNames cfg.secrets)}

      # --no-block: at boot those services wait on this one. try-restart
      # leaves stopped services alone.
      if [ "''${#restart[@]}" -gt 0 ]; then
        systemctl --no-block try-restart "''${restart[@]}"
      fi
      [ "$failures" -eq 0 ]
    '';
  };
in
{
  _class = "nixos";

  options.clb.${optionName} = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = defaultEnable config cfg;
      description = "Enable ${name} secret fetching from the 1Password ${vault} vault via sops-nix.";
    };

    secrets = lib.mkOption {
      description = "${vault} vault secrets written to ${dir}/<name>.";
      default = { };
      type = lib.types.attrsOf (
        lib.types.submodule (
          { name, ... }:
          {
            options = {
              reference = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                example = exampleReference;
                description = "1Password secret reference. Set this or template.";
              };
              template = lib.mkOption {
                type = lib.types.nullOr lib.types.lines;
                default = null;
                example = exampleTemplate;
                description = "File content with {{ op://... }} references, filled in by `op inject`.";
              };
              owner = lib.mkOption {
                type = lib.types.str;
                default = "root";
              };
              group = lib.mkOption {
                type = lib.types.str;
                default = "root";
              };
              mode = lib.mkOption {
                type = lib.types.str;
                default = "0400";
              };
              services = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "systemd services that read it: started after it, restarted when it changes.";
              };
              path = lib.mkOption {
                type = lib.types.str;
                readOnly = true;
                default = "${dir}/${name}";
              };
            };
          }
        )
      );
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = lib.mapAttrsToList (secretName: s: {
      assertion = (s.reference == null) != (s.template == null);
      message = "clb.${optionName}.secrets.${secretName}: set exactly one of reference and template.";
    }) cfg.secrets;

    sops.secrets.${tokenSecret} = {
      owner = tokenOwner config;
      mode = "0400";
    };

    systemd.services = lib.mkMerge (
      [
        {
          ${name} = {
            description = "Fetch secrets from the 1Password ${vault} vault";
            after = [ "network-online.target" ];
            wants = [ "network-online.target" ];
            wantedBy = [ "multi-user.target" ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = lib.getExe fetch;
              RuntimeDirectory = name;
              RuntimeDirectoryMode = "0755";
              # Keep the files when this restarts, e.g. on a switch.
              RuntimeDirectoryPreserve = "yes";
              TimeoutStartSec = "15min";
            };
          };

          "${name}-refresh" = {
            description = "Refresh secrets from the 1Password ${vault} vault";
            after = [ "${name}.service" ];
            requisite = [ "${name}.service" ];
            serviceConfig = {
              Type = "oneshot";
              ExecStart = lib.getExe fetch;
            };
          };
        }
      ]
      ++ map (svc: {
        ${svc} = {
          after = [ "${name}.service" ];
          requires = [ "${name}.service" ];
        };
      }) services
    );

    # Service accounts are rate limited, so hourly.
    systemd.timers."${name}-refresh" = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnUnitActiveSec = "1h";
        OnActiveSec = "1h";
      };
    };
  };
}
