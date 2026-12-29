# Host override file for clb-mini (Home Manager).
{
  _class = "homeManager";

  # Deploys to homelab server hosts (docs/op-agents.md).
  imports = [ ../../modules/common/programs/agent-homelab.nix ];

  clb.cliproxyapi.apiKeyReference = "op://Agents/6ruvdg4nbbpaorev25sr24msi4/credential";
  clb.cliproxyapi.otel = (import ../../lib/ai-hub-otel.nix).client;

  # Obot gateway (docs/ai-hub.md step 15): this host's key, and the vMCPs
  # it grants.
  clb.obot = {
    apiKeyReference = "op://Agents/b2ojosjmlyjqdlytgmskyv5kyq/credential";
    vmcps = {
      personal = "vmcp1vqt8x";
      gl = "vmcp1rtvnp";
      ls = "vmcp14xk66";
    };
  };
}
