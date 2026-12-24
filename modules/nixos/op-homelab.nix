# System secrets from the 1Password Homelab vault, read with the
# `homelab` service account token from sops-nix. op-homelab.service
# writes each secret in clb.opHomelab.secrets to /run/op-homelab/<name> (tmpfs)
# at boot, before the services that read it, and refreshes hourly, restarting
# those services when a value changes. The host sets sops.defaultSopsFile to
# the file holding the token. See docs/op-agents.md.
import ./mk-op-vault.nix {
  optionName = "opHomelab";
  name = "op-homelab";
  vault = "Homelab";
  defaultEnable = _config: cfg: cfg.secrets != { };
  tokenOwner = _config: "root";
  exampleReference = "op://Homelab/item-id/credential";
  exampleTemplate = "DB_PASSWORD={{ op://Homelab/item-id/password }}";
}
