#!/usr/bin/env bash
# Update homelab servers from any machine that can reach them over SSH
# (docs/proxmox-lxc.md). This machine only evaluates; each server builds itself.
#
#   homelab/deploy.sh plan|deploy|rollback [<host>...|all]
#
# Without a host, pick from a list.
set -euo pipefail

# Hosts whose upgrades can't be undone by a rollback. Left out of `all`, and
# deploying one asks for a fresh backup first (or set BACKUP_DONE=1).
one_way=(immich)

usage() {
  echo "usage: task plan|deploy|rollback [-- <host>...|all]" >&2
  exit 2
}
is_one_way() { [[ " ${one_way[*]} " == *" $1 "* ]]; }
remote() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$@"; }

# These functions run under `||`, where `set -e` is off, so each step that can
# fail returns explicitly.

# Runs a command, showing its log only if it fails.
quiet() {
  local log
  log=$(mktemp)
  if "$@" 2>"$log"; then rm -f "$log"; else cat "$log" >&2; rm -f "$log"; return 1; fi
}

# Fails unless the server finished starting and nothing on it has failed.
healthy() {
  local state=
  for _ in $(seq 1 30); do
    state=$(remote "$1" systemctl is-system-running 2>/dev/null </dev/null) || true
    [ "$state" = running ] && return 0
    [ "$state" = degraded ] && break
    sleep 2
  done
  echo "$1 is not healthy: ${state:-unreachable}" >&2
  remote "$1" systemctl --failed --no-legend </dev/null >&2 || true
  return 1
}

plan() {
  local drv new changes
  drv=$(quiet nix eval --raw ".#nixosConfigurations.$1.config.system.build.toplevel.drvPath") || return 1
  quiet nix copy --derivation --to "ssh-ng://$1" "$drv" || return 1
  new=$(quiet remote "$1" nix build --no-link --print-out-paths "'$drv^out'" </dev/null) || return 1
  if [ "$(remote "$1" readlink /run/current-system </dev/null)" = "$new" ]; then
    echo "up to date"
    return 0
  fi
  changes=$(remote "$1" nix store diff-closures /run/current-system "$new" </dev/null) || return 1
  echo "Package changes: ${changes:-none}"
  echo "Service changes:"
  remote "$1" sudo "$new/bin/switch-to-configuration" dry-activate </dev/null 2>&1
}

deploy() {
  nix run --inputs-from . nixpkgs#nixos-rebuild-ng -- switch --no-reexec \
    --flake ".#$1" --build-host "$1" --target-host "$1" --sudo </dev/null || return 1
  healthy "$1"
}

rollback() {
  is_one_way "$1" && echo "note: this doesn't undo $1's database upgrades" >&2
  remote "$1" sudo nixos-rebuild switch --no-reexec --rollback </dev/null || return 1
  healthy "$1"
}

[ $# -ge 1 ] || usage
action=$1
shift
case $action in plan | deploy | rollback) ;; *) usage ;; esac

# Server hosts from the Host table, without the template.
# shellcheck disable=SC2016 # ${n} is Nix
servers=$(nix eval --raw .#nixosConfigurations --apply 'c: builtins.concatStringsSep " "
  (builtins.filter (n: n != "nixos" && c.${n}.config.clb.host.profile == "server")
    (builtins.attrNames c))')

# Without names, pick like `task update` does.
if [ $# -eq 0 ]; then
  { [ -t 0 ] && command -v fzf >/dev/null; } || usage
  if [ "$action" = rollback ]; then
    picker=(--reverse --prompt='rollback> ' --header='Enter: rollback | Esc: cancel')
  else
    # Listed from the top, so Tab moves on to the next server.
    picker=(--multi --reverse --prompt="$action> " --bind=ctrl-a:toggle-all
      --header="Tab: select multiple | Ctrl-A: all | Enter: $action | Esc: cancel")
  fi
  if picked=$(tr ' ' '\n' <<<"$servers" | fzf "${picker[@]}"); then
    # shellcheck disable=SC2086 # one word per host
    set -- $picked
  else
    status=$?
    case $status in 1 | 130) exit 0 ;; *) exit "$status" ;; esac
  fi
fi

hosts=("$@")
if [ "$*" = all ]; then
  [ "$action" = rollback ] && { echo "roll back one host at a time" >&2; exit 2; }
  hosts=()
  for host in $servers; do
    if [ "$action" = deploy ] && is_one_way "$host"; then
      echo "skipping $host: deploy it by name"
    else
      hosts+=("$host")
    fi
  done
fi
for host in "${hosts[@]}"; do
  [[ " $servers " == *" $host "* ]] || { echo "unknown server: $host (have: $servers)" >&2; exit 2; }
done

if [ "$action" = deploy ]; then
  # Deploy only what everyone else can see.
  git fetch --quiet origin main
  if [ -n "$(git status --porcelain)" ] || [ "$(git rev-parse HEAD)" != "$(git rev-parse origin/main)" ]; then
    echo "commit and push to main first, or pull: this checkout isn't origin/main" >&2
    exit 1
  fi
  for host in "${hosts[@]}"; do
    if is_one_way "$host" && [ "${BACKUP_DONE:-}" != 1 ]; then
      [ -t 0 ] || { echo "$host needs a fresh backup first, then BACKUP_DONE=1" >&2; exit 1; }
      read -rp "$host can't be downgraded. Is there a fresh backup? [y/N] " answer
      [ "$answer" = y ] || exit 1
    fi
  done
fi

for host in "${hosts[@]}"; do
  echo "== $action $host"
  "$action" "$host" || { echo "stopped at $host" >&2; exit 1; }
done
