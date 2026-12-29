# Host override file for clb-work (Home Manager).
{
  _class = "homeManager";

  # Deploys to homelab server hosts (docs/op-agents.md).
  imports = [ ../../modules/common/programs/agent-homelab.nix ];

  # Standalone Tailscale app; clb-mini runs the nix-darwin daemon instead.
  clb.homebrew.casks = [ "tailscale-app" ];

  # clb-work roams, so it reaches ai-hub by its tailnet name: the hub's
  # Tailscale Serve HTTPS port, and claude-mem's port directly.
  clb.cliproxyapi.url = "https://ai-hub.mermaid-agama.ts.net:8443";
  home.sessionVariables.CLAUDE_MEM_SERVER_URL = "http://ai-hub.mermaid-agama.ts.net:37877";

  clb.cliproxyapi.apiKeyReference = "op://Agents/dm3ellb7bi2hiohwllegqknlei/credential";
  clb.cliproxyapi.otel = (import ../../lib/ai-hub-otel.nix).client;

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
