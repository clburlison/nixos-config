# Pre-answers Nix's "do you want to allow configuration setting ..." prompt
# for flake nixConfig values, which otherwise hangs nix-direnv. The system
# config (modules/nixos/default.nix, modules/darwin/nix.nix) trusts the same
# caches; that makes them usable but doesn't stop the per-user prompt.
#
# Nix writes this file itself on "trust permanently", so it must stay a
# regular, writable file: merge into it instead of linking it from the store.

{
  config,
  lib,
  pkgs,
  ...
}:

let
  trusted = {
    extra-substituters."https://nixpkgs-ruby.cachix.org" = true;
    extra-trusted-public-keys."nixpkgs-ruby.cachix.org-1:vrcdi50fTolOxWCZZkw0jakOnUI1T19oYJ+PRYdK4SM=" =
      true;
  };
in
{
  home.activation.nixTrustedSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    file=${lib.escapeShellArg "${config.xdg.dataHome}/nix/trusted-settings.json"}
    ${pkgs.coreutils}/bin/install -d -m 755 "''${file%/*}"
    if [ ! -s "$file" ]; then
      printf '{}\n' > "$file"
    fi
    tmp="$(${pkgs.coreutils}/bin/mktemp "$file.XXXXXX")"
    if ${pkgs.jq}/bin/jq -c --argjson trusted ${lib.escapeShellArg (builtins.toJSON trusted)} \
      '. * $trusted' "$file" > "$tmp"; then
      if ${pkgs.diffutils}/bin/cmp -s "$tmp" "$file"; then
        ${pkgs.coreutils}/bin/rm -f "$tmp"
      else
        ${pkgs.coreutils}/bin/chmod 644 "$tmp"
        ${pkgs.coreutils}/bin/mv "$tmp" "$file"
      fi
    else
      ${pkgs.coreutils}/bin/rm -f "$tmp"
      warnEcho "nix: can't parse $file; leaving it unchanged"
    fi
  '';
}
