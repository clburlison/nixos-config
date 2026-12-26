# Builder for Home Manager modules that keep one SSH key from the Agents vault
# in a dedicated ssh-agent at ~/.ssh/<name>.sock (agent-git, agent-homelab).
# <name>-load reads the key with the op-agents service account token, so it
# works while 1Password is locked, and writes the public key to
# ~/.ssh/<name>.pub. The private key never touches disk.
{ name, item }:
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (pkgs.stdenv) isDarwin isLinux;
  home = config.home.homeDirectory;
  vault = "Agents";
  socket = "${home}/.ssh/${name}.sock";
  publicKeyFile = "${home}/.ssh/${name}.pub";
  logFile = "${home}/Library/Logs/${name}.log";
  inherit (config.clb.opAgents) readToken tokenSource;

  load = pkgs.writeShellApplication {
    name = "${name}-load";
    runtimeInputs = [
      pkgs._1password-cli
      pkgs.coreutils
      pkgs.openssh
    ];
    text = ''
      ${readToken}
      export SSH_AUTH_SOCK=${socket}

      # Already loaded: only refresh the public key file.
      if ssh-add -L >/dev/null 2>&1; then
        ssh-add -L | head -n 1 > ${publicKeyFile}
        exit 0
      fi

      if ! OP_SERVICE_ACCOUNT_TOKEN="$(read_token)"; then
        echo "$(date -u +%FT%TZ) no token in ${tokenSource}; skipping" >&2
        exit 0
      fi
      export OP_SERVICE_ACCOUNT_TOKEN

      op read "op://${vault}/${item}/private key?ssh-format=openssh" | ssh-add -q -
      ssh-add -L | head -n 1 > ${publicKeyFile}
      echo "$(date -u +%FT%TZ) loaded ${vault}/${item}" >&2
    '';
  };
in
{
  _class = "homeManager";

  config = lib.mkMerge [
    { home.packages = [ load ]; }

    (lib.mkIf isDarwin {
      launchd.agents."${name}-ssh-agent" = {
        enable = true;
        config = {
          Label = "com.clburlison.${name}-ssh-agent";
          ProgramArguments = [
            "/bin/sh"
            "-c"
            # A stale socket from a crash blocks ssh-agent from binding.
            "rm -f ${socket}; exec ${pkgs.openssh}/bin/ssh-agent -D -a ${socket}"
          ];
          RunAtLoad = true;
          KeepAlive = true;
          StandardErrorPath = logFile;
        };
      };

      # Retries after boot, network loss, or an ssh-agent restart. A no-op once
      # the key is loaded.
      launchd.agents."${name}-load" = {
        enable = true;
        config = {
          Label = "com.clburlison.${name}-load";
          ProgramArguments = [ "${load}/bin/${name}-load" ];
          RunAtLoad = true;
          StartInterval = 300;
          StandardErrorPath = logFile;
        };
      };
    })

    # User services start at boot when the host enables lingering, so the key
    # loads before anyone logs in.
    (lib.mkIf isLinux {
      systemd.user.services."${name}-ssh-agent" = {
        Unit.Description = "ssh-agent for the ${name} key";
        Service = {
          # A stale socket from a crash blocks ssh-agent from binding.
          ExecStartPre = "${pkgs.coreutils}/bin/rm -f ${socket}";
          ExecStart = "${pkgs.openssh}/bin/ssh-agent -D -a ${socket}";
          Restart = "always";
        };
        Install.WantedBy = [ "default.target" ];
      };

      systemd.user.services."${name}-load" = {
        Unit = {
          Description = "Load the ${name} key from 1Password";
          After = [ "${name}-ssh-agent.service" ];
          Requires = [ "${name}-ssh-agent.service" ];
        };
        Service = {
          Type = "oneshot";
          ExecStart = "${load}/bin/${name}-load";
        };
      };

      # Retries after boot, network loss, or an ssh-agent restart. A no-op once
      # the key is loaded.
      systemd.user.timers."${name}-load" = {
        Unit.Description = "Retry loading the ${name} key";
        Timer = {
          OnStartupSec = "10s";
          OnUnitActiveSec = "5min";
        };
        Install.WantedBy = [ "timers.target" ];
      };
    })
  ];
}
