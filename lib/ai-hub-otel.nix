# Tailnet endpoint shared by ai-hub's Serve listener and remote *-hub clients.
let
  servePort = 4318;
in
{
  inherit servePort;
  client = {
    enable = true;
    endpoint = "https://ai-hub.mermaid-agama.ts.net:${toString servePort}";
  };
}
