# T3 Code provider instances. Activation merges them into T3's mutable
# settings.json, keeping every other setting and instance field. Claude
# Code, Codex, and Muse Code (when clb.museCode.enable) run the profile's
# hub wrappers (claude-hub, codex-hub, muse-hub; cliproxyapi.nix) by
# absolute path: the T3 app's PATH may lack the profile. Other modules add
# instances (agy-hub, antigravity.nix).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  bin = name: "${config.home.profileDirectory}/bin/${name}";
  settings = "${config.home.homeDirectory}/.t3/userdata/settings.json";
in
{
  _class = "homeManager";

  options.clb.t3.providerInstances = lib.mkOption {
    type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
    default = { };
    description = ''
      T3 Code provider instances by instance id, deep-merged into
      `.providerInstances` of ~/.t3/userdata/settings.json at activation.
      A built-in driver's default instance has the driver's id.
    '';
  };

  config = {
    clb.t3.providerInstances = {
      claudeAgent = {
        driver = "claudeAgent";
        enabled = true;
        config = {
          enabled = true;
          binaryPath = bin "claude-hub";
        };
      };
      # "Use existing CLI": T3 runs this codex with its usual ~/.codex.
      codex = {
        driver = "codex";
        enabled = true;
        config = {
          enabled = true;
          setupMode = "existing";
          binaryPath = bin "codex-hub";
        };
      };
      # Written either way, so turning Muse off disables T3's instance.
      muse = {
        driver = "muse";
        enabled = config.clb.museCode.enable;
        config = {
          enabled = config.clb.museCode.enable;
          binaryPath = bin "muse-hub";
        };
      };
    };

    home.activation.t3Providers = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      t3=${lib.escapeShellArg settings}
      ${pkgs.coreutils}/bin/install -d -m 755 "''${t3%/*}"
      if [ ! -s "$t3" ]; then
        printf '{}\n' > "$t3"
      fi
      tmp="$(${pkgs.coreutils}/bin/mktemp "$t3.XXXXXX")"
      ${pkgs.jq}/bin/jq \
        --argjson instances ${lib.escapeShellArg (builtins.toJSON config.clb.t3.providerInstances)} \
        '.providerInstances = ((.providerInstances // {}) * $instances)' \
        "$t3" > "$tmp"
      if ${pkgs.diffutils}/bin/cmp -s "$tmp" "$t3"; then
        ${pkgs.coreutils}/bin/rm -f "$tmp"
      else
        ${pkgs.coreutils}/bin/chmod 644 "$tmp"
        ${pkgs.coreutils}/bin/mv "$tmp" "$t3"
      fi
    '';

    # keybindings.json was a Home Manager link; T3 now owns it. Replace the
    # old link with a copy of its content so link cleanup leaves it alone.
    home.activation.t3KeybindingsUnlink =
      lib.hm.dag.entryBetween [ "linkGeneration" ] [ "writeBoundary" ]
        ''
          kb=${lib.escapeShellArg "${config.home.homeDirectory}/.t3/userdata/keybindings.json"}
          if [ -L "$kb" ] && [ -e "$kb" ]; then
            tmp="$(${pkgs.coreutils}/bin/mktemp "$kb.XXXXXX")"
            ${pkgs.coreutils}/bin/cp -L "$kb" "$tmp"
            ${pkgs.coreutils}/bin/chmod 644 "$tmp"
            ${pkgs.coreutils}/bin/mv -f "$tmp" "$kb"
          fi
        '';
  };
}
