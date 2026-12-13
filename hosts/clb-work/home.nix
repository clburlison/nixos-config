# Host override file for clb-work (Home Manager).
{
  _class = "homeManager";

  # Standalone Tailscale app; clb-mini runs the nix-darwin daemon instead.
  clb.homebrew.casks = [ "tailscale-app" ];

  # The local failover proxy to ai-hub (hub-proxy.nix): LAN when home,
  # else the tailnet.
  clb.cliproxyapi.url = "http://127.0.0.1:8317";
  home.sessionVariables.CLAUDE_MEM_SERVER_URL = "http://127.0.0.1:37877";

  clb.cliproxyapi.apiKeyReference = "op://Agents/dm3ellb7bi2hiohwllegqknlei/credential";

  # Obot gateway (docs/ai-hub.md step 15): this host's key, and the vMCPs
  # it grants.
  clb.obot = {
    apiKeyReference = "op://Agents/njhf2me34yhh4ujfzzmcujoqf4/credential";
    vmcps = {
      personal = "vmcp1vqt8x";
      gl = "vmcp1rtvnp";
      ls = "vmcp14xk66";
    };
  };
}
