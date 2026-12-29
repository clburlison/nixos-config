# AI usage analytics. Setup lives in the private ai-analytics repo.
{ inputs, ... }:

let
  ttl14 = {
    ttl = "event_date + INTERVAL 14 DAY DELETE";
  };
in
{
  imports = [ inputs.ai-analytics.nixosModules.default ];

  services.cliproxyapi.settings.observability.logs.request-log = true;
  services.cpa-clickhouse = {
    enable = true;
    # OpenTelemetry Collector on 127.0.0.1:4318, for the *-hub wrappers
    # (clb.cliproxyapi.otel in home.nix). Keep telemetry indefinitely.
    otel = {
      enable = true;
      ttlDays = 0;
    };
  };

  # Keep ClickHouse's own logs small. trace_log (sampling profiler stacks,
  # mostly background threads) grew to ~4G in four weeks and is off. The
  # other unbounded system logs keep 14 days.
  services.clickhouse.serverConfig = {
    trace_log."@remove" = 1;
    query_log = ttl14;
    part_log = ttl14;
    metric_log = ttl14;
    asynchronous_metric_log = ttl14;
  };
}
