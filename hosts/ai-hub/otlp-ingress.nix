# Remote OTLP ingress: lets the *-hub wrappers on a few other hosts send
# telemetry to the loopback collector (cpa-clickhouse.nix), at
# https://ai-hub.mermaid-agama.ts.net:4318. Tailscale Serve terminates TLS
# and identifies the peer, Caddy admits only the peers below, and the
# collector stays on loopback. See docs/ai-hub.md step 14.
{
  config,
  lib,
  ...
}:

let
  inherit (import ../../lib/ai-hub-otel.nix) servePort;
  analytics = config.services.cpa-clickhouse;
  # Loopback only: Serve is the one way in from other machines.
  proxyPort = 14318;
  collector = "127.0.0.1:${toString analytics.otel.port}";

  # Tailnet addresses allowed to send, from `tailscale status --json`. They
  # change only if the node is re-registered.
  clients = {
    devbox = [
      "100.94.146.29"
      "fd7a:115c:a1e0::d93a:921e"
    ];
    clb-mini = [
      "100.114.16.26"
      "fd7a:115c:a1e0::8d3a:101b"
    ];
    clb-work = [
      "100.99.80.84"
      "fd7a:115c:a1e0::f3a:5055"
    ];
  };
in
{
  _class = "nixos";

  config = lib.mkIf (analytics.enable && analytics.otel.enable) {
    services.caddy = {
      # Serve connects from loopback and puts the peer's address in
      # X-Forwarded-For. Strict parsing reads that list from the right, so an
      # address the client put there itself never counts. Scoped to this
      # listener: the viewer (claude-mem-server.nix) trusts no proxy.
      globalConfig = ''
        servers 127.0.0.1:${toString proxyPort} {
          trusted_proxies static 127.0.0.1/32
          trusted_proxies_strict
        }
      '';
      virtualHosts."http://:${toString proxyPort}" = {
        listenAddresses = [ "127.0.0.1" ];
        # No access log.
        logFormat = null;
        # Serve sets Tailscale-User-Login itself, and only for untagged
        # tailnet devices. Upstream gets only the two headers OTLP needs.
        extraConfig = ''
          @otlp {
            method POST
            path /v1/logs /v1/metrics /v1/traces
            header_regexp Tailscale-User-Login .+
            client_ip ${lib.concatStringsSep " " (lib.concatLists (lib.attrValues clients))}
          }
          handle @otlp {
            reverse_proxy ${collector} {
              header_up -*
              header_up Content-Type {http.request.header.Content-Type}
              header_up Content-Encoding {http.request.header.Content-Encoding}
            }
          }
          handle {
            respond 403
          }
          # Handled errors stay out of the error log, which would include the
          # request's headers.
          handle_errors {
            respond {err.status_code}
          }
        '';
      };
    };

    # In the foreground, so the port closes when the unit stops and nothing
    # stays in tailscaled's saved Serve config. The other Serve ports (:443
    # t3-serve, :8443 cliproxyapi.nix) are untouched.
    systemd.services.otlp-tailscale-serve = {
      description = "Serve the OTLP ingress over HTTPS on the tailnet";
      after = [
        "tailscaled.service"
        "caddy.service"
      ];
      wants = [ "tailscaled.service" ];
      wantedBy = [ "multi-user.target" ];
      # Keep retrying: tailscaled may still be connecting at boot.
      startLimitIntervalSec = 0;
      serviceConfig = {
        ExecStart = "${lib.getExe config.services.tailscale.package} serve --yes --https=${toString servePort} http://127.0.0.1:${toString proxyPort}";
        # Ctrl-C is how a foreground serve removes its port.
        KillSignal = "SIGINT";
        # It exits 0 when tailscaled restarts.
        Restart = "always";
        RestartSec = 10;
      };
    };
  };
}
