# nixpkgs settings shared by every builder: overlays and config.
# Takes only the flake inputs; returns plain data.
{ inputs }:

{
  # Overlays for the packages in which we want the latest version
  overlays = [
    (
      final: prev:
      let
        system = prev.stdenv.hostPlatform.system;
        unstable = import inputs.nixpkgs-unstable {
          inherit system;
          config.allowUnfree = true;
        };
        master = import inputs.nixpkgs-master {
          inherit system;
          config.allowUnfree = true;
        };
      in
      {
        antigravity-cli = final.callPackage ../packages/antigravity-cli.nix {
          inherit (unstable) antigravity-cli;
        };
        bun = unstable.bun;
        claude-code = master.claude-code;
        claude-mem = final.callPackage ../packages/claude-mem.nix { };
        cliproxyapi = final.callPackage ../packages/cliproxyapi.nix { inherit (unstable) cliproxyapi; };
        cpa-usage-keeper = final.callPackage ../packages/cpa-usage-keeper.nix { };
        codex = master.codex;
        gemini-cli = unstable.gemini-cli;
        # Stable's 2.x is end-of-life with open CVEs.
        immich = unstable.immich;
        lazygit = unstable.lazygit;
        nerd-fonts = unstable.nerd-fonts;
        linear-cli = final.callPackage ../packages/linear-cli.nix { };
        muse-code = unstable.muse-code;
        openusage = unstable.openusage;
        pi-coding-agent = unstable.pi-coding-agent;
        t3 = final.callPackage ../packages/t3.nix { };
        tree-sitter = unstable.tree-sitter;
        uv = unstable.uv;
        worktrunk = unstable.worktrunk;
        zoxide = unstable.zoxide;
      }
    )
  ];

  # Allow unfree packages.
  config.allowUnfree = true;
}
