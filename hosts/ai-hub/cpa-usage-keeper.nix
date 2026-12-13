# CPA Usage Keeper on ai-hub: usage history, cost estimates, and quota
# tracking for the CLIProxyAPI hub (cliproxyapi.nix). It reads the hub's
# usage queue and management API and keeps the history in SQLite. See
# docs/ai-hub.md step 12.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  port = 8080;
  stateDir = "/var/lib/cpa-usage-keeper";
in
{
  # The hub's management key and the dashboard login password.
  clb.opAgents.secrets.cpa-usage-keeper-env = {
    template = ''
      CPA_MANAGEMENT_KEY={{ op://Agents/lkor5qdk4b5nx6yxsyv6dylnzu/password }}
      LOGIN_PASSWORD={{ op://Agents/mkukxfspopatibg2nopfssehie/password }}
    '';
    services = [ "cpa-usage-keeper" ];
  };

  systemd.services.cpa-usage-keeper = {
    description = "CPA Usage Keeper";
    after = [
      "cliproxyapi.service"
      "network-online.target"
    ];
    wants = [
      "cliproxyapi.service"
      "network-online.target"
    ];
    wantedBy = [ "multi-user.target" ];
    environment = {
      # The hub's HTTP API and its usage queue (RESP on the same port).
      CPA_BASE_URL = "http://127.0.0.1:${toString config.services.cliproxyapi.settings.server.port}";
      # "Back to CPA" link in the dashboard.
      CPA_PUBLIC_URL = "http://ai-hub.mermaid-agama.ts.net:${toString config.services.cliproxyapi.settings.server.port}";
      APP_PORT = toString port;
      TZ = config.time.timeZone;
      WORK_DIR = stateDir;
      # Logs go to the journal.
      LOG_FILE_ENABLED = "false";
    };

    serviceConfig = {
      ExecStart = lib.getExe pkgs.cpa-usage-keeper;
      EnvironmentFile = config.clb.opAgents.secrets.cpa-usage-keeper-env.path;
      DynamicUser = true;
      StateDirectory = "cpa-usage-keeper";
      WorkingDirectory = stateDir;
      Restart = "on-failure";
      RestartSec = "5s";
    };
  };

  # Dashboard from the LAN and the tailnet, like the hub.
  networking.firewall.allowedTCPPorts = [ port ];
}
