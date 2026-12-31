# ai-hub

Headless NixOS host for the AI subscription tooling: a bare-metal mini-PC,
x86_64, wired Ethernet, reached over SSH. It is the hub every other host uses: the Claude and Codex
logins (CLIProxyAPI), usage analytics, the shared memory server
(claude-mem), the MCP gateway (Obot), and a T3 Code server. General
development happens elsewhere. Defined by the `ai-hub` entry in the host
table (`flake.nix`), the NixOS platform aggregator (`modules/nixos/`), and
the host override files in `hosts/ai-hub/` (`system.nix` for this
machine, `hub.nix` for the services). Files named below without a path are
in that directory.

Do the steps in order; each one assumes the ones before it. Where it fits in
the whole setup: [docs/README.md](README.md). To move an existing ai-hub to
new hardware with its data, follow
[ai-hub-migration.md](ai-hub-migration.md) instead; it reuses steps 1 to 6.

| Step | Needs |
| --- | --- |
| [1. Prepare the mini-PC and USB installer](#1-prepare-the-mini-pc-and-usb-installer) | a Mac, a USB drive (2 GB or more) |
| [2. Partition and mount](#2-partition-and-mount) | |
| [3. Generate and push the hardware file](#3-generate-and-push-the-hardware-file-required) | a machine that can push to GitHub |
| [4. Install](#4-install) | |
| [5. SSH in and clone](#5-ssh-in-and-clone) | an SSH agent holding a GitHub key |
| [6. Bootstrap Home Manager](#6-bootstrap-home-manager) | |
| [7. op-agents token](#7-op-agents-token) | the Agents vault items, a Mac with `op` |
| [8. agent-git](#8-agent-git) | 7 |
| [9. Tailscale](#9-tailscale) | |
| [10. T3 Code server](#10-t3-code-server) | 9 |
| [11. CLIProxyAPI hub](#11-cliproxyapi-hub) | 7 |
| [12. CPA Usage Keeper](#12-cpa-usage-keeper) | 7, 11 |
| [13. claude-mem hosted server](#13-claude-mem-hosted-server) | 7, 9, 11 |
| [14. AI usage analytics](#14-ai-usage-analytics) | 11 |
| [15. Obot MCP gateway](#15-obot-mcp-gateway) | 7, 9 |

## 1. Prepare the mini-PC and USB installer

### Firmware (BIOS/UEFI setup)

| Setting | Value |
| --- | --- |
| Boot mode | UEFI only (CSM/Legacy off) |
| Secure Boot | Off. It rejects the unsigned ISO and systemd-boot |
| Restore on AC power loss | Power On, so the hub comes back after an outage |
| Fast Boot | Off, so the firmware sees the USB drive |
| UMA Frame Buffer (iGPU memory) | Smallest offered (512M). The headless hub needs no GPU memory; the default can reserve 4 GB of RAM |
| Network | Wired Ethernet. Reserve a fixed LAN IP for its MAC in DHCP |

### USB installer

Download the Determinate NixOS installer ISO for x86_64 (from
<https://docs.determinate.systems>). The stock minimal ISO from
<https://nixos.org/download> also works: `nixos-install --flake` installs
Determinate Nix from the flake either way. On a Mac, find the USB drive and
write the ISO to it. `dd` overwrites the target, so check the disk number:

```sh
diskutil list external          # find /dev/diskN for the USB drive
diskutil unmountDisk /dev/diskN
sudo dd if=~/Downloads/<installer>.iso of=/dev/rdiskN bs=4m status=progress
diskutil eject /dev/diskN
```

Plug in Ethernet and the USB drive, open the firmware's one-time boot menu
(often F7, F11 or F12) and pick the USB drive's UEFI entry.

## 2. Partition and mount

The disk layout is `disko.nix` (GPT, 1 GiB EFI system partition, ext4 root
on the rest); `system.nix` imports it, so it also defines `fileSystems`.
From the installer console. It logs in as `nixos`, so become root first;
steps 2 through 4 all run as root.

```sh
sudo -i
nix-shell -p git
git clone https://github.com/clburlison/nixos-config /tmp/nixos-config
cd /tmp/nixos-config
lsblk -o NAME,SIZE,MODEL,TRAN
```

If the internal disk isn't `/dev/nvme0n1`, change `device` in
`hosts/ai-hub/disko.nix` and push that with step 3. Then wipe, partition,
format and mount it at `/mnt`, with the disko version pinned in
`flake.lock`. It destroys everything on the disk and asks first:

```sh
nix run --inputs-from . disko -- --mode destroy,format,mount \
  hosts/ai-hub/disko.nix
findmnt -R /mnt   # / and /boot
```

## 3. Generate and push the hardware file (required)

`hardware-configuration.nix` is a placeholder. Generate the real one,
without filesystems (`disko.nix` defines them):

```sh
nixos-generate-config --root /mnt --no-filesystems --show-hardware-config \
  > hosts/ai-hub/hardware-configuration.nix
git add hosts/ai-hub/hardware-configuration.nix
```

Commit and push it **before installing**. Step 5 clones from GitHub, so
every later `task system` uses the placeholder otherwise. The installer
has no GitHub credentials, so copy the file to a Mac and push from there.
On the installer, run `passwd` so root can accept SSH, then on the Mac:

```sh
cd ~/dev/me/nixos-config
scp root@<installer-ip>:/tmp/nixos-config/hosts/ai-hub/hardware-configuration.nix \
  hosts/ai-hub/
git add hosts/ai-hub/hardware-configuration.nix
git commit -m "feat(ai-hub): Add hardware configuration"
git push
```

## 4. Install

Still as root (`sudo -i` again if you left the root shell for step 3):

```sh
nixos-install --flake /tmp/nixos-config#ai-hub
```

`nixos-install` asks for a root password at the end. Then set the user
password once. Wheel `sudo` asks for it, and it is not stored in the repo:

```sh
nixos-enter --root /mnt -c 'passwd clburlison'
```

Remove the USB drive and reboot. If the firmware boots the old entry or
nothing, put "Linux Boot Manager" first in its boot order.

The new install has a new SSH host key, so it can't decrypt the committed
op-agents token yet. Until step 7, `op-agents` fails after a 10-minute
retry at boot, and the hub, Keeper, claude-mem server and Caddy don't
start. That is expected.

## 5. SSH in and clone

Password SSH is off; log in with the key from `lib/ssh-keys.nix`.

Step 6 fetches the private `clb-skills` input over SSH, so forward an agent
that holds a GitHub key. Plain `ssh -A` forwards the empty launchd agent
instead. From a Mac with agent-git set up (`docs/agent-git.md`):

```sh
ssh -o ForwardAgent=~/.ssh/agent-git.sock clburlison@ai-hub
ssh-add -l   # lists the agent-git key
```

On a Mac without agent-git, forward 1Password's agent instead:
`-o "ForwardAgent=~/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"`.

Git comes from Home Manager, so steps 5 and 6 borrow it with
`nix shell nixpkgs#git -c`:

```sh
mkdir -p ~/dev/me
nix shell nixpkgs#git -c git clone https://github.com/clburlison/nixos-config ~/dev/me/nixos-config
cd ~/dev/me/nixos-config
```

Check that the clone has the generated hardware file, not the placeholder:

```sh
! grep -q 'TEMPORARY PLACEHOLDER' hosts/ai-hub/hardware-configuration.nix \
  || echo 'Push the generated hardware file first (step 3)'
```

## 6. Bootstrap Home Manager

The first run installs `home-manager` into `~/.nix-profile`. Git must be
on `PATH`: without it, Nix fetches `clb-skills` with its built-in git
library, which can't use the forwarded agent and fails with
"authentication required but no callback set".

```sh
nix shell nixpkgs#git -c nix run home-manager/release-26.05 -- \
  switch --flake .#clburlison@ai-hub
```

After that, use `task home` (no sudo), `task system` (sudo), or `task switch`.

## 7. op-agents token

The host holds one secret, the op-agents service account token
(`secrets.yaml`, encrypted to this host's SSH host key in `.sops.yaml`).
Every other secret on this host comes from the Agents vault through it
(`docs/op-agents.md`), except Obot's, which it generates itself (step 15).

1. Check that every Agents item this host reads exists: the ai-hub rows
   of [Agents vault items](op-agents.md#agents-vault-items). op-agents
   fetches them all in one run and fails if any is missing, and each service
   that reads one requires it, so one missing item stops the hub, Keeper,
   the claude-mem server and Caddy together. On a first setup,
   `claude-mem-viewer` can't exist yet (step 13 creates the key): create it
   with any placeholder `credential` now.
2. Encrypt the token to this host: "NixOS host" in `docs/op-agents.md`,
   steps 1 to 4. It ends with `task system`, `task home` and
   `op-agents-check`. That `task system` also starts the Obot gateway,
   whose start check needs this host on the tailnet and the sidecar's
   auth key: do step 9's `sudo tailscale up` and step 15's Tailscale
   policy and First start 1 to 3 before it, or `obot.service` fails
   (nothing else depends on it; `sudo systemctl start obot` once they're
   done).

After a reinstall, the host key changes: redo item 2 before `task system`.

## 8. agent-git

Lets the host sign commits and reach GitHub without a forwarded agent. It
reads `op://Agents/tfkslxwej22me7d5z7ufjvwplm` with the token from step 7
(`docs/agent-git.md`, "NixOS hosts").

```sh
agent-git-check
```

Once it passes, switch the clone from step 5 to SSH so pushes use the
agent-git key:

```sh
git remote set-url origin git@github.com:clburlison/nixos-config.git
```

## 9. Tailscale

`tailscaled` starts at boot (`services.tailscale` in `hub.nix`). Log in
once; the node key in `/var/lib/tailscale` reconnects it on every boot
after that:

```sh
sudo tailscale up
tailscale status
```

In the Tailscale admin console, open the machine and choose **Disable key
expiry**, or it drops off the tailnet when the key expires (180 days by
default).

The tailnet address is pinned as `clb.aiHub.tailnetIp` in `system.nix`
(Postgres and the viewer bind it). It is stable per node; after
re-registering the node, check `tailscale ip -4` and update it.

## 10. T3 Code server

The `t3-serve` user service (`home.nix`) runs `t3 serve` on port 3773 on
all interfaces and also publishes it over HTTPS on the tailnet with
Tailscale Serve. Lingering starts it at boot. Serve needs step 9 done and
HTTPS certificates enabled for the tailnet (admin console > DNS > HTTPS
Certificates).

- Direct: `http://ai-hub:3773` from the LAN or the tailnet (plain HTTP).
- Tailnet HTTPS: the `https://ai-hub.mermaid-agama.ts.net` URL.

```sh
systemctl --user status t3-serve
journalctl --user -u t3-serve
t3 pair --tailscale   # pairing link through the tailnet HTTPS URL
t3 pair               # direct; swap the printed host for ai-hub:3773
```

## 11. CLIProxyAPI hub

`cliproxyapi.nix` runs [CLIProxyAPI](https://github.com/router-for-me/CLIProxyAPI)
as the `cliproxyapi` system service, following
<https://gist.github.com/t3dotgg/59a521d2ee8d70aaf90e280c175072af>. Claude
and Codex accounts sign in here once; every other machine uses this host as
its API endpoint. It listens on port 8317 on all interfaces (plain HTTP):

- LAN: `http://192.xxx.xxx.xxx:8317` (ai-hub's LAN IP)
- Tailnet: `http://ai-hub.mermaid-agama.ts.net:8317`

The module comes from nixpkgs-unstable; `packages/cliproxyapi.nix` pins a
newer release. Its Claude cloaking reports a fixed Claude Code version
upstream, and models that need a newer client are refused ("Claude Code
2.1.x does not support this model") until the pin moves to a release that
reports a newer one. Nix writes `/var/lib/cliproxyapi/config.yaml` at every
start, so change settings in `cliproxyapi.nix`, not the management panel.
Account logins live in `/var/lib/cliproxyapi` and are kept.

### Keys

Each host has a distinct client access key in its own `CLIProxyAPI token <host>`
item. ai-hub also uses its key for the claude-mem worker. Their UUIDs are in [op-agents.md](op-agents.md#agents-vault-items).
The `password` field of `CLIProxyAPI` is the management key. The hub reads
all four access keys through op-agents; its own is readable by the host user.
The VM has hub access disabled.

Generate each access key independently (e.g. `sk-` plus `openssl rand -hex 32`).
To roll out new host keys, apply the hub configuration first, then each client
configuration and refresh op-agents. On Macs run `op-agents-load`; on NixOS
run `sudo systemctl start op-agents-refresh`. To rotate a key, update its item
and refresh the hub and that host promptly. Requests may fail between refreshes.
The management key can be generated with `openssl rand -hex 32`.

OpenRouter is also an upstream (`api-keys.openai-compatibility` in
`cliproxyapi.nix`): clients call the listed aliases (`glm-5.3`,
`kimi-k3.1-pro`, ...) with the hub's access key, and the hub sends the
OpenRouter key. Codex doesn't list them; pi gets Kimi, GLM and DeepSeek as
its `ai-hub` provider (`~/.pi/agent/models.json`, from
`modules/common/programs/cliproxyapi.nix`). Only listed models are exposed; add more from
<https://openrouter.ai/models>. The key is the `credential` of `OpenRouter`
in the Agents vault; create one at <https://openrouter.ai/keys>.

### Account logins

Sign accounts in with `sudo cliproxyapi-login`, which runs the binary as
the service user with the service's config and `-no-browser`, so each login
prints a URL to open on your laptop. The running service picks up new
accounts without a restart.

Claude's browser login is the annoying one: its OAuth callback lands on
port 54545 on ai-hub, not on the laptop with the browser. Fix: open a
tunnel from the laptop first and keep it open:

```sh
ssh -L 54545:localhost:54545 -L 1455:localhost:1455 ai-hub
```

Then, in that SSH session on ai-hub, run once per account:

```sh
# Claude
sudo cliproxyapi-login -claude-login

# Codex, either device code
sudo cliproxyapi-login -codex-device-login

# Or Codex browser login (uses the 1455 tunnel)
sudo cliproxyapi-login -codex-login

# Muse Code (Meta), device code
sudo cliproxyapi-login -meta-login
```

Meta's terms say a Muse Code subscription is for use with the Muse Code CLI.
Only the `muse` CLI uses the hub's Meta login here, but Meta may still
answer a proxied request with 403 `client_attestation_denied`.

Check accounts in the panel at `http://ai-hub:8317/management.html`
(management key) and verify from another machine:

```sh
curl -s http://ai-hub.mermaid-agama.ts.net:8317/v1/models \
  -H "Authorization: Bearer <api key>" | head -c 300
```

### Clients

On each enabled host, `claude-hub`, `codex-hub`, `pi-hub`, and `agy-hub` route
their agents through the hub (`modules/common/programs/cliproxyapi.nix`,
`antigravity.nix`), in the usual `~/.claude`, `~/.codex`, `~/.pi`, and
`~/.gemini`. The stock `claude`, `codex`, `pi`, and `agy` keep the
provider's own login and behavior. The `*-hub` wrappers read the key at
each run and set
`ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN`, and
`CLAUDE_CODE_PROMPT_CACHE_TTL=1h` for Claude (through a custom base URL it
otherwise caches for 5 minutes, not the subscription's 1 hour), and a
`cliproxyapi` model provider for Codex. `settings.json` and `config.toml`
stay untouched. Without the key, a `*-hub` wrapper runs its stock command
unchanged. T3 Code runs the `*-hub` wrappers: on each enabled host, activation
merges its Claude and Codex (**Use existing CLI**) providers, and Muse
Code's (disabled unless `clb.museCode.enable`), into
`~/.t3/userdata/settings.json`, with each wrapper's absolute path
(`modules/common/programs/t3.nix`, `clb.t3.providerInstances`).

**Daybreak Blue**: `codex-hub` offers it on the models whose hub catalog
entry says `enrollment_required` (e.g. GPT-6 Sol and Luna), so T3 Code's
**Cyber Access** picker lists Standard and Daybreak Blue there. Standard
stays the default. The picker doesn't grant access: OpenAI must approve a
Codex account on the hub (<https://chatgpt.com/cyber>), which then needs a
fresh browser login with its hardware key
(`sudo cliproxyapi-login -codex-login`). List approved accounts in `CLIPROXYAPI_DAYBREAK_ACCOUNTS`
(`hosts/ai-hub/cliproxyapi.nix`): Blue requests use only those, and other
requests use every account. A 403 "not authorized for this workspace" means
a listed account isn't approved. `codex-hub exec -c daybreak=true` doesn't
work: `exec` wants an OpenAI login.

Muse Code (`muse-hub`) is off by default; `clb.museCode.enable = true;` in a
host override turns it on. It reads its endpoint only from settings.json: `--base-url`
makes it withhold its key, and `-c` works only on `exec` and `serve`. So
activation merges `endpoint_transport` (the hub's `/v1`, bearer auth) into
the mutable `~/.config/muse/settings.json` and leaves every other setting
alone. That pin is global, so Muse Code is installed only as `muse-hub`,
which exports the hub key as `META_API_KEY`. Before it runs, Muse fetches
`/muse-code/models` from the origin's root, which CLIProxyAPI serves since
v8.0.70. Upstream builds that list from every provider's models;
`patches/cliproxyapi-muse-catalog-meta-only.patch` keeps it to the models a
Meta credential serves, so the Muse picker shows only Muse models.

The Antigravity CLI (`agy`, and `agy-hub`) is on for every workstation
(`clb.antigravity.enable`, `modules/common/programs/antigravity.nix`).
`agy-hub` sets agy's model gateway (`AGY_LLM_GATEWAY_*`) to the hub in OpenAI
format, since Claude tool calls fail through the Gemini format. agy rejects
a plain-http gateway unless it's on loopback, so `clb.antigravity.hubUrl`
must be loopback (ai-hub itself) or https. Other hosts
default to the hub's tailnet HTTPS port, `https://ai-hub.mermaid-agama.ts.net:8443`
(Tailscale Serve, `cliproxyapi-tailscale-serve.service`), so they need
Tailscale up. `clb.antigravity.models` lists the models agy
offers, and the first is the default. Activation merges claude-mem's hooks
and MCP server into `~/.gemini/config/hooks.json` and `mcp_config.json`,
plus the host's Obot vMCPs. agy can't read a key at connect time, so the
Obot key is written into `mcp_config.json` (mode 600) and refreshed at each
switch. Skills from agent-skills sync to `~/.gemini/config/skills`.

In T3 Code, use the built-in **Antigravity** provider: activation enables
it with `agy-hub` as its binary, so it uses the hub. T3 accepts a custom
binary only when its name or real path ends in `agy`, so `agy-hub` is a
link to a script named `agy`. T3 runs agy with a private `GEMINI_HOME`,
`~/.t3/userdata/providers/antigravity/<sha256 of "antigravity">`, and at
each start links `~/.gemini`'s skills and `AGENTS.md`/`GEMINI.md` into it;
activation links `hooks.json` and `mcp_config.json` into its `config/`.
agy groups the hub's per-effort names (below) into one model with a
**Thinking Level** setting, in its own `/model` and in T3 Code. The first-listed name is the default level. agy
labels each group with that id (e.g. `claude-opus-5-5-high`) and takes no
display names, so `agy-hub` runs `agy acp` through a `jq` filter that
swaps in the `label`s from `lib/effort-models.nix` (Gemini 4 Neon, Claude
Opus 5.5). T3 Code shows those; agy's own `/model` still shows ids. The
hub's ids don't change, so other clients' lists are unaffected.

The hub serves some models once per reasoning effort
(`lib/effort-models.nix`), for every client: the Antigravity account's
Gemini and Claude models (e.g. `gemini-4-neon-low` through
`gemini-4-neon-xhigh`, `claude-opus-5-5-low` through `-high`). Codex
account models get none: Codex lists every hub GPT model, so the per-effort
names showed there as duplicate rows, and agy lists the Antigravity account
alone. A `model-alias` picks the upstream model and a `requests.payload` rule on the
name sets its effort, replacing any effort the client sends. Upstream names
stay listed. The Claude account's `claude-opus-5-5` keeps its name, so it
stays off agy's list: agy would show it as a second, effort-less Opus.
Gemini 3 models are hidden (`excluded`). Any client can also append an
effort to any model, e.g. `claude-opus-5-5(xhigh)`; the hub applies it, but
such names aren't listed in `/v1/models`.

ai-hub uses `http://127.0.0.1:8317` and reads the op-agents file
directly (`hosts/ai-hub/home.nix`). Macs on the home LAN use
`http://ai-hub.home.clb.ai:8317`. clb-work roams, so it uses the hub's
tailnet HTTPS port, `https://ai-hub.mermaid-agama.ts.net:8443`, and needs
Tailscale up. Macs read
op-agents' keychain cache of each Mac’s CLIProxyAPI key
(`docs/op-agents.md`), which works while 1Password is locked. No per-Mac
step beyond the op-agents token.

Check that cache writes use the 1-hour TTL: run
`claude-hub -p hello --output-format json` and look for
`ephemeral_1h_input_tokens` in `usage.cache_creation`. The 1-hour request
travels partly in the `anthropic-beta` header, so the hub must forward it.

Use the stock `claude` for claude.ai connectors, which only load with the
claude.ai login. To drop the hub on a Mac (e.g. clb-work), so the `*-hub`
wrappers act like the stock commands and Muse Code loses its endpoint
pin, set `clb.cliproxyapi.enable = false;` in its host override
file, then drop the cache:
`security delete-generic-password -s op-agents:cliproxyapi-api-key`.

## 12. CPA Usage Keeper

`cpa-usage-keeper.nix` runs [CPA Usage Keeper](https://github.com/Willxup/cpa-usage-keeper)
as the `cpa-usage-keeper` system service: usage history by model, account,
and client key, cost estimates, latency, and credential quotas for the hub.
It subscribes to the hub's usage queue (`observability.usage` in
`cliproxyapi.nix`; records wait up to an hour) and keeps the history in
SQLite under `/var/lib/cpa-usage-keeper`, with daily backups there.

Keeper needs CLIProxyAPI 8.0.12 or later, which `packages/cliproxyapi.nix`
covers.

The dashboard listens on port 8080 on all interfaces:

- LAN: `http://192.xxx.xxx.xxx:8080`
- Tailnet: `http://ai-hub.mermaid-agama.ts.net:8080`

It reads the hub with the management key. The login password is the
`password` of `cpa-usage-keeper` in the Agents vault:

```sh
sudo cat /run/op-agents/cpa-usage-keeper-env
journalctl -fu cpa-usage-keeper
```

To rotate the password, change it in 1Password (e.g. `openssl rand -hex 16`),
then `sudo systemctl start op-agents-refresh`. Keeper restarts and accepts
only the new password, but browsers already logged in keep their session
(7 days); revoke them on Keeper's sessions page.

## 13. claude-mem hosted server

`claude-mem-server.nix` runs upstream's Docker Compose stack
(<https://docs.claude-mem.ai/hosted-server>) as the `claude-mem-server`
system service, pinned to a release tag. Compose builds the images locally,
so the first `task system` start takes several minutes. The server listens
on port 37877 on all interfaces. Each host's hooks and MCP server connect to
it (`docs/claude-mem.md`, "Hosted server") at `ai-hub.home.clb.ai:37877`;
clb-work uses the tailnet name, `http://ai-hub.mermaid-agama.ts.net:37877`.

Postgres credentials are generated once into
`/var/lib/claude-mem-server/postgres.env`. Postgres only reads them when it
creates its volume, so keep that file as long as the volume exists.

`sudo claude-mem-server-compose` is `docker compose` with this stack's files:

```sh
systemctl status claude-mem-server
sudo claude-mem-server-compose ps
sudo claude-mem-server-compose logs -f claude-mem-worker
# Keys and projects (no secrets):
sudo claude-mem-server-compose exec claude-mem-server \
  bun /opt/claude-mem/scripts/server-service.cjs server keys
```

### Generation

Four worker replicas generate observations through the CLIProxyAPI hub (step 11),
with the OpenAI subscription logins there. `claude-mem-server.nix` sets the
provider (`openrouter`, which takes any OpenAI-compatible base URL), the
base URL (`http://host.docker.internal:8317/v1`, the Docker host gateway,
since 127.0.0.1 in the container is the container) and the model
(`gpt-6-luna`; list the hub's models with `GET /v1/models`). The key is the
ai-hub client access key, filled in from `op://Agents/nqeqx4nfgr7hqagnxggmjwqq54/credential` by
op-agents.

The Secure Note `claude-mem-server-env` in the Agents vault holds any other
worker env as a dotenv, e.g.
`OPENROUTER_API_KEY=<openrouter.ai key, unused while the hub is set>`. Edit
the note to change it. op-agents picks up a changed note within the hour and
restarts the service; `sudo systemctl start op-agents-refresh` does it now.

To go back to openrouter.ai, drop `CLAUDE_MEM_OPENROUTER_BASE_URL` and the
rendered key env file, and set the model to an OpenRouter one (for example
`~anthropic/claude-haiku-latest`).

### API keys

Keys are shown once, at creation. Save each one in the Agents vault right
away (`docs/op-agents.md`). Pass `--team` and `--project` so the key lands
on the existing project (`local-hook-project`,
`CLAUDE_MEM_SERVER_PROJECT_ID` in `modules/common/programs/claude-mem.nix`);
without them the CLI bootstraps its own.

Keep the team named `local-hook-team`. Upstream finds it by that name in
`server keys rotate`, the installer's server bootstrap and `api-key create`
without `--team`; after a rename each of those creates a new, empty team
and project.

```sh
sudo claude-mem-server-compose exec -T claude-mem-server \
  bun /opt/claude-mem/scripts/server-service.cjs server api-key create \
  --name <name> --scope <scopes> \
  --team b5819eed-7f22-4054-b5da-9e31515d1a00 \
  --project 3bee384a-652b-4947-bd36-027c429b4589
```

| 1Password item (Agents) | Scopes | Used by |
| --- | --- | --- |
| `claude-mem-rw` | `memories:read,memories:write` | hooks and the MCP server on every host (`docs/claude-mem.md`, "Hosted server") |
| `claude-mem-viewer` | `memories:read` | the viewer proxy below, through op-agents |

Revoke a key with `server api-key revoke <id>`. To rotate a host key,
create a new one, save it in 1Password, update every host, then revoke the
old one. Don't use `server keys rotate`: it mints a key for the bootstrap
project and writes it into the local `settings.json` only.

On a first setup, create `claude-mem-rw` and `claude-mem-viewer` here, and
replace the placeholder `claude-mem-viewer` from step 7.

### Viewer

The server serves the memory viewer at `/`, but the viewer's browser code
sends no API key, so opened directly on 37877 every data call gets 401 and
the page stays empty. Caddy fronts it on the tailnet:
<http://ai-hub.mermaid-agama.ts.net:37878>. It adds the `claude-mem-viewer`
read key to every request.

Anyone who reaches that port reads as the key's team, so it is
tailnet-only: Caddy binds the tailnet address, the firewall opens 37878
only on `tailscale0`, and requests from outside `100.64.0.0/10` and
`fd7a:115c:a1e0::/48` get 403.

The viewer is read-only (the key has no write scope). New rows show on
reload; the server pushes only processing status. My Work needs a local
worker, so it is unavailable.

To rotate the key, create a new `memories:read` key, replace the
`credential` in `claude-mem-viewer`, then revoke the old one. op-agents
restarts Caddy within the hour, or now with
`sudo systemctl start op-agents-refresh`.

### Postgres

Postgres is published on the tailnet address only (`clb.aiHub.tailnetIp` in
`system.nix`), for database clients. The password is in
`/var/lib/claude-mem-server/postgres.env`:

```sh
psql postgres://claude_mem:<password>@100.75.137.72:5432/claude_mem
```

### Upgrading

Change `version` and `hash` in `claude-mem-server.nix`. Back up first and
follow upstream's "Upgrading the Postgres image" when the Postgres image
changes:

```sh
sudo claude-mem-server-compose exec postgres \
  sh -c 'pg_dumpall -U "$POSTGRES_USER"' > claude-mem-backup.sql
```

## 14. AI usage analytics

`cpa-clickhouse.nix` tracks our AI usage analytics. Setup and usage live in
the private `ai-analytics` repo (the `ai-analytics` flake input, fetched
over SSH like `clb-skills`).

### Agent telemetry

An OpenTelemetry Collector (`services.cpa-clickhouse.otel`) writes the
agents' own telemetry to `otel_*` tables in the same ClickHouse and keeps it
indefinitely (`ttlDays = 0`). It listens on `127.0.0.1:4318` only, with no
authentication and no firewall port.

`clb.cliproxyapi.otel` (`modules/common/programs/cliproxyapi.nix`) makes
`claude-hub`, `codex-hub`, and `agy-hub` export to it, T3 Code sessions
included. Each host opts in through its `home.nix`.

- ai-hub uses `http://127.0.0.1:4318` directly. devbox, clb-mini and clb-work
  use `(import ../../lib/ai-hub-otel.nix).client` for the HTTPS endpoint.
  Other hosts keep telemetry off. The module accepts only HTTPS or loopback
  HTTP URLs.
- Claude Code and Codex send logs, traces and metrics. Antigravity sends
  logs and traces. Each carries `host.name` and `hub.host`, the client
  host's name in the host table.
- The wrappers clear inherited telemetry variables. Claude Code also gets
  a settings file to pin the destination and disable content logging. Managed
  policy and explicit CLI settings can override wrapper defaults.
- Keep the receiver private. Codex can send raw tool arguments. The collector
  keeps listed metadata attributes and clears log bodies. Proxy request
  logging stays unchanged.
- Without the hub key, or with the hub disabled, a wrapper adds no telemetry
  settings. The stock commands, `pi-hub`, and `muse-hub` never do.

Check it with `systemctl status opentelemetry-collector`. Agents already
running keep their old settings until restarted. The `ai-analytics` repo has
sample joins and disk usage queries in `otel/queries.sql`. Check storage
growth against free space before changing retention. Reducing `ttlDays`
also expires existing telemetry.

### Remote telemetry ingress

`hosts/ai-hub/otlp-ingress.nix` routes remote exports over the tailnet.
The collector stays on loopback. No LAN or public firewall port opens.

```text
*-hub wrapper
  -> https://ai-hub.mermaid-agama.ts.net:4318   Tailscale Serve (TLS, identity)
  -> http://127.0.0.1:14318                     Caddy (allowlist)
  -> http://127.0.0.1:4318                      collector
```

Codex can include raw tool arguments in the encrypted request. ai-hub
filters them at the collector before writing OTel data to ClickHouse.
Only use a trusted endpoint.

Caddy accepts only POST requests to `/v1/logs`, `/v1/metrics` and `/v1/traces`
with a Serve login and an address in `clients`. It trusts `X-Forwarded-For`
only from loopback on this listener and reads it from the right. It drops
client headers except content type and encoding and keeps no access log.

`otlp-tailscale-serve.service` runs Serve in the foreground and retries every
10 seconds. Stopping the unit closes only the telemetry port. T3 Code (443)
and the hub (8443) keep their saved configuration.

Tagged devices lack a Serve login and get 403. If a device re-registers
with new addresses, update `clients` and switch ai-hub. Check the current
addresses and services on ai-hub.

```sh
tailscale status --json |
  jq '.Peer[] | select(.HostName | IN("devbox", "clb-mini", "clb-work")) | {HostName, TailscaleIPs}'
systemctl is-active otlp-tailscale-serve caddy opentelemetry-collector
tailscale serve status    # lists 443, 4318 and 8443
ss -ltn | grep 4318       # loopback and tailnet only
```

An empty export from each client should return 200 and store nothing.
Unlisted clients that can reach Serve should get 403.

```sh
curl --noproxy '*' -sS -o /dev/null -w '%{http_code}\n' \
  -H 'Content-Type: application/json' -d '{}' \
  https://ai-hub.mermaid-agama.ts.net:4318/v1/logs
```

After running the wrappers, verify arrivals on ai-hub.

```sh
cpa-ch -q "SELECT ResourceAttributes['hub.host'] AS host,
  ServiceName, max(Timestamp) FROM otel_logs GROUP BY ALL"
```

To remove remote exports, drop the three client assignments and the
`otlp-ingress.nix` import in `hub.nix`, then switch the affected hosts.

## 15. Obot MCP gateway

`obot.nix` runs [Obot](https://docs.obot.ai), an MCP gateway. It
does each provider's OAuth once (Gmail, Sheets/Drive, Outlook, Slack, Zoom,
Linear), stores the grants encrypted, refreshes them, and serves the tools
to every Mac through vMCPs (virtual MCP servers). It replaces the
claude.ai connectors, which an `ANTHROPIC_BASE_URL` setup can't reach.
Obot's LLM gateway is unused; CLIProxyAPI stays the model router.

A Docker Compose stack with pinned images, run by `obot.service`:

- `obot`: the server, embedded Postgres in `/var/lib/obot/data`. No host
  port: Docker would forward it over the network the MCP containers
  share. `sudo obot-netns <cmd>` runs a command in its network namespace
  (e.g. `curl http://127.0.0.1:8080/api/healthz`). It mounts the Docker socket to start local MCP
  servers, so it is root-equivalent on this host. Keep anything that
  shouldn't trust it off ai-hub.
- `tailscale`: a sidecar in Obot's network namespace that joins the
  tailnet as its own node `ai-hub-mcp` (`tag:mcp-gateway`) and serves
  `https://ai-hub-mcp.mermaid-agama.ts.net` with the ts.net cert. It hands
  requests to Obot over loopback, so decrypted traffic never crosses the
  Docker network the MCP containers share. If Docker restarts a crashed
  Obot, the sidecar loses that namespace; `obot-watchdog.timer` probes the
  HTTPS endpoint every 5 minutes and restarts `obot.service` when it fails. The host's own Serve :443 belongs to t3-serve.

Known limit (upstream): Obot talks to the MCP servers it runs in
containers over plain HTTP on that shared Docker network, and Docker gives
containers `NET_RAW`, so a compromised local MCP server could spoof a peer
and read another local server's tool calls. Those containers also reach
Obot directly over HTTP (they need to), so one could hammer the login and
trip its per-account throttle; and Obot publishes each one on a
`127.0.0.1` host port, which local processes on ai-hub can reach without
Obot's checks. Prefer catalog entries that are remote (hosted by the
provider, proxied by Obot itself) over local containers, and run local
ones only from sources you trust.

Login is Obot's Local auth provider with one preconfigured owner
(`ownerEmail` in `obot.nix`), so no one else can sign in. (Google and
GitHub sign-in only restrict by email domain.)

The embedded Postgres gets a random password and listens on loopback only
(on Postgres's command line at every start, verified after), so the MCP
containers Obot starts on its network can't reach the database.

### Secrets

The server's secrets are generated on the host at the first start, into
`/var/lib/obot/secrets` (root only), never into the Agents vault: every
Mac can read that vault and none needs these.

| File | Holds |
| --- | --- |
| `encryption.yaml` | the credential encryption key (AES-GCM). Losing it loses every stored grant; never change it on an existing install |
| `obot.env` | the Postgres password (fixed at initdb) and the owner's one-time setup token |
| `ts-authkey` | the Tailscale auth key you add below; only read while the sidecar has no state |

After the first start, save `encryption.yaml` and `obot.env` in your
**Private** vault (one Secure Note each): `sudo cat
/var/lib/obot/secrets/<file>`. The backups don't contain them, and a
restored database needs both: the key decrypts it and the Postgres password
opens it. `obot-prepare` refuses to start a database whose secrets are
missing rather than generate new ones.

### Tailscale policy

In the tailnet policy file (admin console > **Access controls**). Rules
only add access, so a narrow grant does nothing while the default allow-all
rule (`{"src": ["*"], "dst": ["*"], "ip": ["*"]}`, or an `acls` entry
with `*` to `*:*`) is still there: replace it with what your devices need,
leaving `tag:mcp-gateway` out of every other rule. The Macs are tagged
`tag:dev-host`, so they aren't `autogroup:member` (ai-hub and phones are);
every rule names both. With grants:

```hujson
"tagOwners": {
  "tag:dev-host": ["autogroup:admin"],
  "tag:mcp-gateway": ["autogroup:admin"],
},
"grants": [
  // Your devices reach each other (replaces allow-all; narrow as you like).
  {"src": ["autogroup:member", "tag:dev-host"], "dst": ["autogroup:member", "tag:dev-host"], "ip": ["*"]},
  // Only your devices reach the gateway, and only on 443.
  {"src": ["autogroup:member", "tag:dev-host"], "dst": ["tag:mcp-gateway"], "ip": ["tcp:443"]},
],
"tests": [
  {"src": "you@example.com", "accept": ["tag:mcp-gateway:443"], "deny": ["tag:mcp-gateway:22"]},
  {"src": "tag:dev-host", "accept": ["tag:mcp-gateway:443", "100.75.137.72:22", "100.75.137.72:8317"], "deny": ["tag:mcp-gateway:22"]},
  // The gateway reaches nothing, e.g. ai-hub's tailnet address.
  {"src": "tag:mcp-gateway", "deny": ["100.75.137.72:22", "100.75.137.72:8317"]},
],
```

Use your login instead of `you@example.com`, and your login instead of
`autogroup:member` if the tailnet has other users. ai-hub's own start check
reaches the gateway as a member device. The policy won't save while a test
fails. Tagged nodes get only what a rule gives them, so the gateway can't
reach other tailnet devices.

### First start

`obot.service` fails its start (and takes its containers down) until Obot
answers and the sidecar serves HTTPS as `ai-hub-mcp`, so do these before the first
`task system` that includes `obot.nix`:

1. Tailnet HTTPS certificates on (admin console > **DNS > HTTPS
   Certificates**; t3-serve already needs them).
2. Tailscale admin console > **Settings > Keys > Generate auth key**:
   reusable off, ephemeral off, pre-approved, tag `tag:mcp-gateway` (the
   policy above must exist first).
3. On ai-hub (`read -s` keeps it out of history; fish: `read -s key`):

   ```sh
   read -rs key
   sudo install -d -m 0700 /var/lib/obot /var/lib/obot/secrets
   printf '%s' "$key" | sudo install -m 0400 /dev/stdin /var/lib/obot/secrets/ts-authkey
   unset key   # fish: set -e key
   ```

4. `task system`. `sudo obot-compose ps` shows both containers and
   `tailscale status` lists `ai-hub-mcp`.
5. From a Mac on the tailnet, open
   `https://ai-hub-mcp.mermaid-agama.ts.net/activate#token=<setup token>` (the
   token is in `sudo cat /var/lib/obot/secrets/obot.env`), set a password
   (12+ characters), and sign in with the owner email.
6. Save `encryption.yaml` and `obot.env` (Secrets, above).
7. Check that the gateway isn't reachable off the tailnet: from a phone on
   cellular with Tailscale off, the URL doesn't resolve.

The activation link is valid for 7 days from the first start. If it
expires before you use it, replace only the token line in `obot.env`
(keep `POSTGRES_PASSWORD`; the database expects it) and restart. In bash
(fish has no heredocs); the token is made and written inside the root
shell, so it never reaches a command line or sudo's log:

```sh
sudo sh -s <<'EOF'
set -e
f=/var/lib/obot/secrets/obot.env
T="$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"
[ "${#T}" -eq 64 ]
export T
awk '/^OBOT_SERVER_LOCAL_AUTH_INITIAL_OWNER_SETUP_TOKEN=/ { print "OBOT_SERVER_LOCAL_AUTH_INITIAL_OWNER_SETUP_TOKEN=" ENVIRON["T"]; next } { print }' "$f" > "$f.tmp"
chmod 0400 "$f.tmp"
mv "$f.tmp" "$f"
systemctl restart obot
EOF
```

The sidecar keeps its node in the `tailscale-state` volume. If that volume
is lost, delete the old `ai-hub-mcp` machine in the admin console (or the
new one comes up as `ai-hub-mcp-1`, which no client uses), write a fresh
auth key to `ts-authkey`, and `sudo systemctl restart obot`.

### Upstream OAuth apps

Prefer Obot's catalog entries. Register this redirect URI on each OAuth
app (Obot's MCP OAuth callback; confirm it on the server's configuration
page): `https://ai-hub-mcp.mermaid-agama.ts.net/oauth/mcp/callback`. Every
browser that does a login must be on the tailnet.

- Google Cloud OAuth client (Gmail, Sheets, Drive). In Testing mode
  refresh tokens expire after 7 days. Workspace accounts: set the user type
  to **Internal** (no verification, no expiry). Personal @gmail.com: Gmail's
  scopes are restricted, so expect a weekly re-login in Testing, or publish
  unverified and accept the warning screens; check Google's current policy
  first.
- Microsoft Entra app registration (Outlook / M365).
- Slack app, Zoom app. Linear: OAuth or a personal API key.

### Accounts and vMCPs

1. Add one server per account, with the account in its name:
   `gmail-work`, `gmail-personal`, `sheets-work`, `outlook`, `slack`, ...
   Authorize each once.
2. **vMCPs > Create vMCP**, drag in the servers. For each component choose
   **Managed** tools, expose only the ones you use, and set a prefix equal
   to the server name (`gmail-work_`), so tool names say which account.
   One vMCP (`personal`) or several (`comms`, `work`).
3. Put each vMCP in `clb.obot.vmcps` in the host override file
   (`hosts/<host>/home.nix`) of each Mac whose key grants it: the Claude
   Code server name and the ID after `/mcp-connect/` in its **Connect
   URL**.

### Per-host API keys

One API key (`ok1-...`) per Mac (Obot > **Identity & Access > API
Keys**), named after the host and limited to the vMCPs above. Save each in
the Agents vault as an API Credential named `MCP hub token <host>` (e.g.
`MCP hub token clb-work`), key in `credential`. Each host's override file points `clb.obot.apiKeyReference`
at its own item; op-agents caches it in the keychain (`docs/op-agents.md`).
Any host's op-agents token can read every item, so a compromised host
exposes all the keys; rotate them all then. To cut off one Mac, revoke its
key in Obot; the others keep working.

`modules/common/programs/obot.nix` adds every vMCP to Claude Code
(`programs.claude-code.mcpServers`, loaded by `claude-hub`) and Codex
(`-c mcp_servers.*` in `codex-hub`), over Streamable HTTP, with a headers helper that reads
the cached key at each connect. After creating the item, run
`launchctl kickstart -k gui/$(id -u)/com.clburlison.op-agents-load` and
`op-agents-check`. Check with `/mcp` in `claude-hub` or `codex-hub`, or (bash and fish; the
key goes through stdin, not argv):

```sh
printf 'header = "Authorization: Bearer %s"\n' "$(security find-generic-password -s op-agents:obot-api-key -a "$USER" -w)" \
  | curl -fsS -K - https://ai-hub-mcp.mermaid-agama.ts.net/api/me
```

Clients that only do stdio can use `mcp-proxy` as a bridge.

### Backups

`obot-backup.timer` runs daily at about 04:15: it stops `obot`, archives
`/var/lib/obot/data` to `/var/lib/obot/backups/obot-data-<version>-<time>.tar.gz`,
starts it again, and keeps 14 days. A failed run leaves no partial
archive. The encryption key isn't in the archive; it is in your Private
vault (Secrets, above). The archives stay on this host's disk, and
nothing copies them off it yet. Run one now with `sudo systemctl start obot-backup`.

Restore, onto the same pinned version (the archive name says which). The
archive may predate a key revocation, so bring it up with the sidecar off
(loopback only) and revoke again before the tailnet can reach it. The
`restore-pending` marker keeps `obot.service` from starting the stack,
reboots included, until you remove it:

1. On a fresh host, put the saved `encryption.yaml` and `obot.env` in
   `/var/lib/obot/secrets` first (`sudo install -m 0400`), and the
   Tailscale auth key as in First start.
2. Restore the data dir and start Obot alone. Stop on any error; on a
   retry, run the whole block again (it takes everything down first and
   extracts into a fresh directory):

   ```sh
   set -e
   sudo touch /var/lib/obot/restore-pending /var/lib/obot/initialized
   sudo systemctl stop obot
   sudo obot-compose down
   sudo rm -rf /var/lib/obot/data.new
   sudo install -d -m 0711 /var/lib/obot/data.new
   sudo tar -C /var/lib/obot/data.new -xzf /var/lib/obot/backups/obot-data-<...>.tar.gz
   [ ! -e /var/lib/obot/data ] || sudo mv /var/lib/obot/data "/var/lib/obot/data.old-$(date +%s)"
   sudo mv /var/lib/obot/data.new /var/lib/obot/data
   sudo obot-compose up --detach --force-recreate obot
   ```

   (fish: drop `set -e` and run the lines one by one, stopping at any
   error.)

3. On ai-hub, `sudo obot-ui` (foreground; Ctrl-C ends it): Obot's UI on
   a socket only you can open. From a Mac,
   `ssh -L 8090:/run/obot-ui/ui.sock ai-hub` and open
   `http://localhost:8090` in Chrome or Firefox (Safari drops Obot's
   `Secure` session cookie on plain HTTP), in a private window, and sign
   in as the owner. The backup also restores old browser sessions and the
   old password:
   - Under **Identity & Access > API Keys**, delete every key revoked
     after the backup was taken (or every key, and issue new ones).
   - If the backup predates a password change, or the restored password
     may be known to someone else: **Identity & Access > Users**, reset
     the owner's password to a new one. That also signs out every other
     session.
   - Otherwise (the restored password is the one you use now): **Log out
     all other sessions** in your account menu.
   If the backup predates the owner's activation, there is no password to
   sign in with: activate instead. If the link has expired, run the token
   refresh from First start without its `systemctl restart obot` line.
   Stop `obot-ui` (Ctrl-C; it stays in the old container's network), run
   `sudo obot-compose up --detach --force-recreate obot`, then `sudo
   obot-ui` again (the SSH forward can stay open). Open
   `http://localhost:8090/activate#token=<setup token>` through the
   tunnel.
4. `sudo rm /var/lib/obot/restore-pending && sudo systemctl restart obot`:
   starts the sidecar and runs the checks.

### Upgrade

1. Read the release notes between the pinned and the new version. A new
   embedded Postgres major refuses to start until migrated (Obot's
   "Upgrade embedded PostgreSQL" doc).
2. `sudo systemctl start obot-backup`.
3. Bump `version` in `obot.nix`, `task system`.
4. Recheck: `/mcp` connects on each Mac, a Gmail and an Outlook tool work.

The Tailscale sidecar image is pinned separately (`tailscaleImage`).

### Checks

- Off the tailnet the URL fails; on it, HTTPS works.
- Every Mac calls tools without a new login.
- Two Google accounts show as separate, prefixed tool sets.
- Gmail and Outlook tools still work more than 24 hours after login
  (refresh works).
- Revoking one host's key blocks only that host.
- A backup restores onto a fresh data dir with the same pinned version.

## Notes

- `system.stateVersion` in `system.nix` is pinned at install. Don't bump it
  without reading the NixOS release notes.
- If the Determinate module fails on `nixos-26.05`, drop
  `determinate.nixosModules.default` from `modules/nixos/default.nix` and keep
  the stock `nix.settings`.
- `homeConfigurations."clburlison@ai-hub".activationPackage` can't be
  evaluated from a Mac without an `x86_64-linux` builder. `agent-skills-nix`
  reads each transformed `SKILL.md` (our `linear-cli` skill) from a
  derivation built for the target system, which is import from derivation.
  `config.home-files` and the rest of the config evaluate fine. On the host
  itself, `task test-home` and `task home` evaluate and build normally.
