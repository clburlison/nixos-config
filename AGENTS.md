# Agent Guidelines

## Git History

- Keep history linear. Squash related changes into one commit and use `git pull --ff-only`. If branches diverge, rebase unpublished commits onto the upstream branch.
- Update the private homelab flake pin with `task update -- homelab-config`.
  Keep private service details in `homelab-config`, including in commit messages.
- prefer `task` commands over direct calls

## Build & Test

- **Apply Config**: `task switch` (`task system` with sudo, then `task home` for standalone Home Manager)
- **Verify/Test**: `task test` (`task test-system` runs `darwin-rebuild check` or `nixos-rebuild test`; `task test-home` runs `home-manager build`)
- **Agent Verification**: Run full system builds and apply/test tasks (`task switch`, `task test`, and their `system`/`home` parts) only when the user explicitly requests them, including through a delegated rollout; they are slow and `switch` changes the live host. `task system` sudo is passwordless from `~/dev/me/nixos-config`; `task test-system` on a Mac still prompts for a password. Otherwise verify with incremental Nix builds of individual packages and hash generation. Run `nixfmt` for modified Nix files.
- **Homelab servers**: `task plan|deploy|rollback -- <host>` (`docs/proxmox-lxc.md`). Deploy or roll back only when the user asks; `plan` changes nothing.
- **Linting**:
  - Lua: `stylua` (config in `dotfiles/config/nvim/.stylua.toml`)
  - Nix: Standard `nixfmt` (2 spaces indent)

## Code Style & Conventions

- **Formatting**: Use 2 spaces for indentation in both Nix and Lua files.
- **Lua**: Prefer single quotes (`'`) and avoid call parentheses where possible.
- **Nix**: Follow `flake.nix` patterns; add new hosts to the host table in `flake.nix`.
- **Structure** (terms defined in `CONTEXT.md`):
  - `lib/`: Builders (`mksystem.nix`, `mkhome.nix`) and shared data (`nixpkgs.nix`, `host-option.nix`, `ssh-keys.nix`, `homelab-ssh-keys.nix`).
  - `modules/common/`: Home Manager configuration shared by every host (`default.nix`), plus per-profile modules (`workstation.nix`, `server.nix`); branches only on `pkgs.stdenv` and `clb.host.profile`.
  - `modules/darwin/`, `modules/nixos/`: Platform aggregators, plus optional per-profile modules (`<profile>.nix`).
  - `hosts/<name>/`: Host override files (`system.nix`, `home.nix`).
  - `dotfiles/`: User-space application configs (Neovim, Fish, etc.).
- **Changes**: When adding packages, check `overlays` in `lib/nixpkgs.nix` first. Use `unstable` only if necessary. No module compares host names; put host-specific settings in a host override file.

## Agent skills

### Issue tracker

Issues are tracked in GitHub Issues for `clburlison/nixos-config`. See `docs/agents/issue-tracker.md`.

### Triage labels

Uses the five canonical triage labels. See `docs/agents/triage-labels.md`.

### Domain docs

Uses a single-context domain-doc layout. See `docs/agents/domain.md`.
