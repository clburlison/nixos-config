# Shared AI-agent memory

Where this fits in the setup order: [docs/README.md](README.md).

`modules/common/programs/claude-mem.nix` enables claude-mem for Claude Code,
Codex, and Muse Code (when `clb.museCode.enable`). `packages/claude-mem.nix` packages the published npm
bundles and a packaging-maintained runtime dependency lock. Nothing invokes the
upstream installer during Home Manager activation.

## Apply and use

1. Make new files known to Git before using the repository's normal flake-based
   `task switch`. Review/apply the configuration yourself; no activation is
   performed by the package tests.
2. Restart your terminals/agents.
3. The hosted server generates observations, so hooks use no Claude plan and
   need no local login. Each host needs its server key ("Hosted server").
4. In Codex, use `/hooks` to review and trust the added hook definitions. A Nix
   generation changing their commands can require fresh approval. No approval
   state is generated or bypassed.
5. Check the server viewer ("Reaching the server"), then verify that an
   ordinary session's observations are available in a later session;
   connectivity alone does not prove capture.

Only `claude-hub` loads the Nix plugin, and the Nix MCP servers, through
`--plugin-dir` flags (`modules/common/programs/claude-mem.nix`). The stock
`claude` is the unwrapped binary, with no Nix plugins.
Only `codex-hub` supplies inline hook and MCP `--config` overrides, leaving
your existing `~/.codex/config.toml`, `hooks.json`, trust records, and login
writable; the stock `codex` is the unwrapped binary. Existing file-based hooks
still run. `codex-hub` takes precedence for the nine
inline hook event keys it supplies; don't separately configure those same
claude-mem hooks or install its native Codex plugin.

With Muse Code on, Muse loads claude-mem hooks and MCP recall from its user
`settings.json`.
Home Manager refreshes those entries and keeps other hooks, MCP servers,
and the model proxy endpoint. Start a new Muse session after activation.

Claude receives upstream plugin skills; Codex additionally receives
`mem-search` and `smart-explore` without replacing its other skills.

## Hosted server

Hooks on every host send to the hosted server on ai-hub
(`docs/ai-hub.md` step 13): `home.sessionVariables` set
`CLAUDE_MEM_RUNTIME=server`, the server URL (tailnet name), and the project
ID. The server stores memory in Postgres and generates observations itself.
There is no local fallback: the package wrappers force `CLAUDE_MEM_RUNTIME=server`
and `CLAUDE_MEM_WORKER_AUTOSTART=false`, so nothing is written to local SQLite.
Events sent while the server is unreachable, or without a key, are dropped, not
queued (`[server-fallback]` in `~/.claude-mem/logs`).

Search by meaning runs on the server with pgvector
(`CLAUDE_MEM_SERVER_VECTOR_SEARCH=true` in `claude-mem-server.nix`). Upstream's
`CLAUDE_MEM_SEARCH_BY_MEANING` only affects a local worker, so it is not set.

Recognized secrets are redacted (`CLAUDE_MEM_REDACT_ENABLED=true`) by the hooks
before they send and again by the server before it stores. Rows stored before
this was enabled are unchanged.

Session variables only reach agents started from a login shell. Agents
launched by a launchd/systemd service (e.g. T3 Code) fall back to
`~/.claude-mem/settings.json`, so activation also merges those three keys there
and stops a leftover local worker when they change.

### Per host: the API key

The key is `op://Agents/km6jcvd4csynqybiycznsd4tly/credential`
(`memories:read,memories:write`). Nix supplies it on every host from the
Agents vault through `op-agents`, so set the op-agents token first
(`docs/op-agents.md`); no hand edits to `settings.json`.

1. Hooks: activation writes `CLAUDE_MEM_SERVER_API_KEY` into
   `~/.claude-mem/settings.json` (mode 0600) with the other server keys, and
   pins the legacy `CLAUDE_MEM_SERVER_BETA_*` fallbacks to match (beta key
   empty). Darwin reads op-agents' keychain cache, or 1Password directly on
   a first activation; ai-hub reads `/run/op-agents/claude-mem-api-key`.
   If the key can't be read, activation warns and keeps the current one. A
   host without a key captures nothing.

2. MCP server, for search and memory tools in Claude Code: Nix manages it
   (`programs.claude-code.mcpServers.claude-mem` in
   `modules/common/programs/claude-mem.nix`), at the host's server URL plus
   `/v1/mcp`. Its `headersHelper` reads the key at each connect, from the
   same source. Activation removes an old hand-added user-scope `claude-mem`
   entry.

3. Approve the Codex hooks ("Apply and use" step 4).

To rotate the key, see "API keys" in `docs/ai-hub.md`, then run
`op-agents-load` (Darwin) and `task home` on every host.

### Reaching the server

Hosts on the home LAN use the LAN name `ai-hub.home.clb.ai`, so they
need no Tailscale. clb-work roams, so it uses the tailnet name and needs
Tailscale up: upstream says not to expose the server to the internet.

Existing SQLite memory is not migrated: the server has no import path.

The memory viewer for the server is
<http://ai-hub.mermaid-agama.ts.net:37878> (tailnet only; `docs/ai-hub.md`,
"Viewer").

## Runtime policy and limitations

- No local worker runs. The packaged worker-script override prevents mutable
  marketplace caches from superseding the Nix runtime.
- `~/.claude-mem` (or `CLAUDE_MEM_DATA_DIR`) stays writable for settings, logs,
  and markers. A `claude-mem.db`, `chroma/`, or `backups/` there is left over
  from the old local worker and is unused.
- Asserted patches keep that worker's stale health and login warnings out of
  SessionStart.
- All 25 supported smart-file grammar libraries are compiled at build time.
  A narrow, asserted patch directs MCP lookup to their store directory instead
  of compiling inside your home. The Nix Tree-sitter CLI (currently 0.26.11)
  replaces the npm package's downloaded 0.26.9 executable; grammar libraries and
  queries use the same Nix CLI. The npm native Node bindings are unused.
- The wrappers bind Node/Bun/tool paths and the server-only policy. Telemetry defaults off (`CLAUDE_MEM_TELEMETRY=false`,
  overridable in the inherited environment). Settings otherwise remain writable.
- Do not run `npx claude-mem install/update/repair` or install a second marketplace
  copy alongside this configuration. Updates are through Nix. The exposed
  `claude-mem` is the **hook launcher**, not npm's installer CLI;
  `claude-mem --version` prints launcher protocol **8**, not package semver.
- Back up the server's Postgres before upgrades (`docs/ai-hub.md`,
  "Upgrading").

## Package verification (no system activation)

```sh
package=$(nix build --no-link --print-out-paths 'path:.#darwinConfigurations.clb-mini.pkgs.claude-mem')
python3 packages/claude-mem/runtime-smoke.py "$package"
```

`path:.` includes new, untracked implementation files during development. The
package build checks hook metadata, TOML overlays, grammar linking, and launcher
protocol. The smoke test uses an isolated HOME and a stub server, preserves
sample Codex files, and checks that hooks send to the server with secrets
redacted, that no local worker or database appears (even with a missing key or
unreachable server), MCP, smart parsing, and rejection of a newer mutable cache.
It makes no external model/login calls and does not replace a real capture test.

## Updating

Use the package task from the repository root:

```sh
task packages:update-claude-mem                       # latest npm release
task packages:update-claude-mem -- 15.6.0             # specific release
task packages:update-claude-mem -- 15.6.0 --dry-run   # validate without replacing files
```

The updater verifies registry SHA-512 integrity, checks the actual bundle/hook
adaptations in staging, merges root/plugin runtime manifests, regenerates the
lock with lifecycle scripts disabled, computes the archive and `npmDepsHash`
hashes using the locked nixpkgs tooling, and formats the package. Files are only
replaced after validation succeeds; concurrent edits are not overwritten.

This deliberately refuses releases whose bundle patches or dependency policies
need manual adaptation. Review upstream migration notes and adapter changes,
then update `prepare.py`/checks as needed. The updater does not build or activate
a system, change the flake lock, or update the server pin in
`hosts/ai-hub/claude-mem-server.nix`; keep the two versions the same. Run the individual package build and runtime
smoke test above before applying. This reuses published bundles, not a claim of
reproducing those bundles from Git.
