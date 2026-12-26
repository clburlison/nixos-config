# SSH to homelab service hosts with the shared homelab key, for agents and
# while 1Password is locked. Those hosts authorize it through
# lib/homelab-ssh-keys.nix; dotfiles/ssh/hosts/homelab lists the hosts that
# use it. See docs/op-agents.md.
import ./mk-op-ssh-agent.nix {
  name = "agent-homelab";
  item = "qc65c4gbffahnx5a2xnmr55ec4"; # homelab automation
}
