# Proxmox LXC servers

NixOS server hosts (`profile = "server"` in `flake.nix`) default to Proxmox
LXC containers via `modules/nixos/server.nix`, which imports nixpkgs'
`proxmox-lxc.nix` module and enables Docker by default. A host can disable
those defaults. Homepage runs on a Proxmox VM.

The `nixos` entry in the Host table is the bare server config used to build the
Proxmox LXC template tarball. Each new server is cloned from that template and
switched to its own Host table entry.

## 1. Build the template tarball

On an `x86_64-linux` Nix host (such as `ai-hub`):

```sh
nix build .#nixosConfigurations.nixos.config.system.build.tarball
ls -lh result/tarball/
```

Copy the resulting `.tar.xz` to Proxmox's CT template cache on `nas02-proxmox`:

```sh
scp result/tarball/*.tar.xz root@<proxmox-host>:/mnt/pve/nas02-proxmox/template/cache/nixos-lxc.tar.xz
```

## 2. Create the `template-nixos` Proxmox template

On the Proxmox host (adjust VMID, rootfs storage, and bridge as needed):

```sh
pct create 1003 nas02-proxmox:vztmpl/nixos-lxc.tar.xz \
  --hostname template-nixos \
  --arch amd64 \
  --ostype nixos \
  --unprivileged 1 \
  --features nesting=1,keyctl=1 \
  --dev0 /dev/net/tun \
  --cores 2 \
  --memory 2048 \
  --swap 512 \
  --rootfs nvme-raid:20 \
  --net0 name=eth0,bridge=vmbr0,ip=dhcp \
  --onboot 1

pct template 1003
```

- `nesting=1,keyctl=1` is required for systemd and Docker inside an
  unprivileged LXC.
- `--dev0 /dev/net/tun` exposes the TUN device needed for Tailscale (to add it
  to an existing CT: `pct set <vmid> --dev0 /dev/net/tun` followed by
  `pct stop <vmid> && pct start <vmid>`).
- Convert to a template **before** starting the container so each clone gets
  its own SSH host keys, `/etc/machine-id`, and first-boot
  `register-nix-paths` run.

## 3. Provision a new server (example: `gitea`)

1. Add the host to `flake.nix` with `profile = "server"`:

   ```nix
   gitea = {
     system = "x86_64-linux";
     platform = "nixos";
     user = "clburlison";
     profile = "server";
   };
   ```

   Add per-host overrides in `hosts/gitea/system.nix` and/or
   `hosts/gitea/home.nix` as needed, and the host to
   `dotfiles/ssh/hosts/homelab`, then commit and push.

2. Clone `template-nixos` in Proxmox and set the CT hostname to the short
   Host table name (`gitea`, with DNS domain `home.clb.ai`). `proxmox-lxc.nix`
   reads `/etc/hostname` and network settings from Proxmox by default
   (`manageHostName = false`, `manageNetwork = false`).

3. Start the container from the Proxmox host (wheel `sudo` is passwordless;
   optionally set a console password with
   `pct exec <vmid> -- /run/wrappers/bin/passwd clburlison`):

   ```sh
   pct start <vmid>
   ```

4. Deploy it from clb-mini or clb-work, which load the homelab SSH key:

   ```sh
   task deploy -- gitea
   ```

   Use the guest's LAN address for bootstrap if its deploy alias uses the
   tailnet. Deploy Tailscale before enrolling a fresh guest. For hosts using
   `clb.opHomelab`, create the encrypted host token in the private repo before
   deploying the service.

5. Attach any NAS bind mounts or GPU devices as Proxmox admin. Add the guest
   to the intended backup job and verify the first backup. The private
   `homelab-config` runbooks list mount paths, devices, and backup exclusions.

## 4. Update servers

From an up-to-date checkout on clb-mini or clb-work:

```sh
git pull --ff-only
task update -- nixpkgs nixpkgs-unstable   # new versions; commits flake.lock
git push

task plan                # show package and service changes
task deploy              # update servers, one at a time
task rollback            # return one server to its previous version
```

Each opens a list to pick servers from. To skip it, name them:
`task deploy -- gitea jellyfin`, or `task deploy -- all`.

- The Mac only evaluates the configuration. Each server downloads and builds its
  own, so the Mac's architecture doesn't matter, and servers need no access to
  the private `homelab-config` repo.
- `deploy` only works from a clean checkout that matches `origin/main`. It stops
  at the first server with a failed service.
- `all` skips Immich, because its database upgrades can't be undone. Back it up
  (`vzdump`), then run `task deploy -- immich`.
- A NixOS rollback restores the software and configuration generation. Use
  guest or service backups to restore persistent data and databases.
- For changes in `homelab-config`, push them there, then
  `task update -- homelab-config`.
- Servers keep five versions for rollbacks (`modules/nixos/server.nix`).
- Home Manager isn't applied on these servers.
