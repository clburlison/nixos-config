# System secrets from the 1Password Agents vault, read with the host's one
# sops-nix secret: the `agents` service account token. op-agents.service
# writes each secret in clb.opAgents.secrets to /run/op-agents/<name> (tmpfs)
# at boot, before the services that read it, and refreshes hourly, restarting
# those services when a value changes. The host sets sops.defaultSopsFile to
# the file holding the token. See docs/op-agents.md.
import ./mk-op-vault.nix {
  optionName = "opAgents";
  name = "op-agents";
  vault = "Agents";
  defaultEnable = config: cfg: config.clb.host.profile == "workstation" || cfg.secrets != { };
  # Readable by the host user for agent-git and op-agents in Home Manager
  # (modules/common/programs/op-agents.nix).
  tokenOwner = config: config.clb.host.user;
  exampleReference = "op://Agents/nqeqx4nfgr7hqagnxggmjwqq54/credential";
  exampleTemplate = "API_KEY={{ op://Agents/item/field }}";
}
