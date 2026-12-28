# op-agents: one secret per host

Where this fits in the setup order: [docs/README.md](README.md).

Every host holds exactly one secret: the token for the `agents` 1Password
service account. That account can only read the `Agents` vault, and every
other secret the hosts need lives there, except the Obot gateway's server
secrets, generated on ai-hub (`docs/ai-hub.md` step 15). What a host can
reach is what you put in `Agents`; your Private and other vaults stay out
of reach.

- `modules/common/programs/op-agents.nix` (Home Manager, every host):
  - `op-agents`: `op` as the service account, e.g.
    `op-agents read op://Agents/nqeqx4nfgr7hqagnxggmjwqq54/credential`.
  - `op-agents-check`: tests the token, and on Darwin each cached secret.
  - Darwin: the token is in the login keychain (service
    `op-agents-service-account`), which stays unlocked while the screen and
    1Password are locked. `op-agents-set-token` stores it.
    `clb.opAgents.secrets` lists Agents items that the `op-agents-load`
    launchd job caches into the keychain (service `op-agents:<name>`) at login
    and hourly. Wrappers read the cache, so they're fast and work offline.
  - NixOS: reads the token from `/run/secrets/op-agents-token`.
- `modules/nixos/op-agents.nix` (system, every NixOS host):
  - sops-nix decrypts the token from the host's `secrets.yaml` to
    `/run/secrets/op-agents-token`. It is the only sops secret, unless the
    host also uses [op-homelab](#op-homelab).
  - `clb.opAgents.secrets` lists secrets that `op-agents.service` writes to
    `/run/op-agents/<name>` (tmpfs) at boot. Each takes a `reference`, or a
    `template` with `{{ op://... }}` references for env files (`op inject`).
    Services listed in a secret's `services` start after it.
  - `op-agents-refresh.timer` refetches hourly and restarts the services
    whose secrets changed.

Consumers: agent-git (`docs/agent-git.md`), the CLIProxyAPI client key
(`modules/common/programs/cliproxyapi.nix`), and ai-hub's services
(`docs/ai-hub.md`).

## op-homelab

`modules/nixos/op-homelab.nix` does the same for homelab service hosts, with
a separate service account that reads only the `Homelab` vault, so those hosts
never hold the `agents` token. Both modules come from
`modules/nixos/mk-op-vault.nix`. The Badger and torrent hosts use it.

- `clb.opHomelab.secrets` takes the same options as `clb.opAgents.secrets`.
  `op-homelab.service` writes them to `/run/op-homelab/<name>`, and
  `op-homelab-refresh.timer` refetches hourly.
- It is off until a host lists a secret. The private `homelab-config`
  repo holds the sops-encrypted `secrets/<host>.yaml` file with
  `op-homelab-token`, readable by root on the host.
- Workstation hosts also enable op-agents. Use `profile = "server"` for a
  host that should hold only the Homelab token.
- There is no Home Manager side: no `op-homelab` command or Darwin cache.

### Homelab SSH key

Server hosts accept a second key, `lib/homelab-ssh-keys.nix`, next to the
personal one. `modules/common/programs/agent-homelab.nix` keeps its private
half in its own ssh-agent (`~/.ssh/agent-homelab.sock`), the same way as
agent-git, so agents can deploy while 1Password is locked. Only clb-mini and
clb-work import it, in their `home.nix`. `dotfiles/ssh/hosts/homelab` lists the
hosts that use the key; add each new server there.

The key logs in as a user with passwordless sudo. So anything that can read
`Agents` is root on every server host and can read its Homelab token too.

- **Test**: `SSH_AUTH_SOCK=~/.ssh/agent-homelab.sock ssh-add -l`
- **Logs**: `~/Library/Logs/agent-homelab.log` on Darwin;
  `journalctl --user -u agent-homelab-load` on NixOS.
- **Rotate**: replace the item, update its ID in `agent-homelab.nix` and the
  public key in `lib/homelab-ssh-keys.nix`, and apply to the server hosts
  first. Then apply on both Macs, run
  `SSH_AUTH_SOCK=~/.ssh/agent-homelab.sock ssh-add -D`, and
  `agent-homelab-load`.

## Agents vault items

References use item UUIDs so item titles can change without breaking services.

**Boot** marks the items ai-hub's system services read through
`op-agents.service`. It fetches them all in one run and fails if any is
missing, and every service that reads one requires it, so they must all
exist before the `task system` in `docs/ai-hub.md` step 7.

| Item | Field | Boot | Used by |
| --- | --- | --- | --- |
| `git-agent` (`tfkslxwej22me7d5z7ufjvwplm`) (SSH Key) | `private key`, `public key` | | agent-git, every host |
| `homelab automation` (`qc65c4gbffahnx5a2xnmr55ec4`) (SSH Key) | `private key`, `public key` | | SSH to server hosts, clb-mini and clb-work |
| `Proxmox API token (ai-agents)` (`kdavoiiqbqhzxdw2iqwsczxehq`) (API Credential) | `username` (token ID), `credential` | | Proxmox API audit and management within the agent pool (private `homelab-config` repo) |
| `CLIProxyAPI token ai-hub` (`nqeqx4nfgr7hqagnxggmjwqq54`) (API Credential) | `credential` | yes | ai-hub wrappers and claude-mem worker |
| `CLIProxyAPI token clb-mini` (`6ruvdg4nbbpaorev25sr24msi4`) | `credential` | yes | clb-mini wrappers and hub |
| `CLIProxyAPI token clb-work` (`dm3ellb7bi2hiohwllegqknlei`) | `credential` | yes | clb-work wrappers and hub |
| `CLIProxyAPI token devbox` (`oznsh5skngt2wqoezgk6gprrwa`) | `credential` | yes | devbox wrappers and hub |
| `CLIProxyAPI` (`lkor5qdk4b5nx6yxsyv6dylnzu`) | `password` (the management key) | yes | hub panel, CPA Usage Keeper |
| `OpenRouter` (`2mwj5f4tks4pars5j3icauba5i`) (API Credential) | `credential` | yes | hub's OpenRouter upstream |
| `cpa-usage-keeper` (`mkukxfspopatibg2nopfssehie`) (Password) | `password` | yes | Keeper dashboard login |
| `claude-mem-server-env` (`7bv4etwqvit3a6fifed7e3to44`) (Secure Note) | `notesPlain` | yes | claude-mem worker dotenv |
| `claude-mem-viewer` (`fnwwiupzguyb6eitropscwsepi`) (API Credential) | `credential` (`memories:read` key) | yes | claude-mem viewer proxy (Caddy) on ai-hub |
| `MCP hub token clb-work` (`njhf2me34yhh4ujfzzmcujoqf4`), `MCP hub token clb-mini` (`b2ojosjmlyjqdlytgmskyv5kyq`), `MCP hub token devbox` (`rix6nb7vcyaog5agivxwgzgtxy`) (API Credential) | `credential` (Obot API key) | | Obot MCP servers in Claude Code on that host (`docs/ai-hub.md` step 15) |
| `claude-mem-rw` (`km6jcvd4csynqybiycznsd4tly`) (API Credential) | `credential` (`memories:read,memories:write` key) | yes | claude-mem hooks and MCP server on every host (`docs/claude-mem.md`) |

To add one: create the item in `Agents`, then add it to
`clb.opAgents.secrets` (system or Home Manager) and point the consumer at its
`path` (NixOS) or `readCommand` (Darwin).

## One-time setup

1Password.com > **Developer > Service Accounts > New**:

- Name: `agents`
- Vault: `Agents`, **read** only. Grant access when creating it; you may not
  be able to change vault access afterwards.
- Copy the token. 1Password shows it once. Save it as an API Credential in
  your Private vault, not `Agents`. The current item is
  `op://Private/ztezaqx7cdcf65dgxtawptugaq/credential` in the `my` account.

Reading it below needs `op` signed in as you; see "Before you start" in
`docs/agent-git.md`.

## Mac

After `task switch`:

```sh
op read --account my "op://Private/ztezaqx7cdcf65dgxtawptugaq/credential" | op-agents-set-token
op-agents-check
```

Without a pipe it reads the clipboard. It checks the token with `op whoami`,
stores it, clears the clipboard, and reloads `op-agents-load` and
agent-git. Don't use `security add-generic-password -w` at its prompt: the
prompt truncates input at 128 characters.

## NixOS host

For ai-hub this is step 7 of `docs/ai-hub.md`; create the Boot items
above first.

1. On the host, convert its SSH host key to an age recipient:

   ```sh
   nix run nixpkgs#ssh-to-age -- < /etc/ssh/ssh_host_ed25519_key.pub
   ```

   Add it to `.sops.yaml` under `keys`, with a `creation_rules` entry for
   `hosts/<name>/secrets.yaml`.

2. On a Mac signed in to `op`, in the repo root, encrypt the token to it:

   ```sh
   op read --account my "op://Private/ztezaqx7cdcf65dgxtawptugaq/credential" \
     | sed 's/^/op-agents-token: /' \
     | nix run nixpkgs#sops -- encrypt --filename-override hosts/<name>/secrets.yaml \
       --input-type yaml --output-type yaml /dev/stdin > hosts/<name>/secrets.yaml
   ```

   Only the host can decrypt the file, so to change it, rerun this instead of
   `sops edit`.

3. Set `sops.defaultSopsFile = ./secrets.yaml;` in `hosts/<name>/system.nix`.
   Commit, push, pull on the host, then `task system` and `task home`.
4. Run `op-agents-check` and `systemctl status op-agents`.

Reinstalling a host changes its host key. Repeat steps 1 to 3.

## Operations

- **Logs**: `~/Library/Logs/op-agents.log` on Darwin;
  `journalctl -u op-agents -u op-agents-refresh` on NixOS.
- **Refresh now**: `launchctl kickstart -k gui/$(id -u)/com.clburlison.op-agents-load`
  on Darwin; `sudo systemctl start op-agents-refresh` on NixOS.
- **Rotate a secret**: change it in `Agents`. Hosts pick it up within the
  hour, or refresh now. NixOS restarts the services that read it.
- **Rotate the token**: create a new token for the service account, update
  it in your Private vault, run `op-agents-set-token` on every Mac and redo
  step 2 of "NixOS host" for each NixOS host, then revoke the old one.
- **Machine compromised**: rotate the token and every secret in `Agents`.

## Limits

- Any process running as you can read the token, and so everything in
  `Agents`. Keep only agent secrets there.
- On NixOS, one missing or unreadable item fails `op-agents.service`, and
  with it every service that reads any of its secrets.
- On NixOS, boot needs 1Password reachable: `op-agents.service` retries for
  10 minutes, and services that need its secrets wait for it. After that,
  `sudo systemctl restart op-agents` and the waiting services.
- Service accounts are rate limited, hence the hourly refresh.
- Darwin needs a logged-in session to read the keychain.
