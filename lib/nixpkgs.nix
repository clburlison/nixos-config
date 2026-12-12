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
        # Drop with the nixpkgs-master input once unstable has antigravity-cli >= 1.5.22.
        master = import inputs.nixpkgs-master {
          inherit system;
          config.allowUnfree = true;
        };
      in
      {
        antigravity-cli = master.antigravity-cli;
        bun = unstable.bun;
        claude-code = unstable.claude-code;
        claude-mem = final.callPackage ../packages/claude-mem.nix { };
        cliproxyapi = final.callPackage ../packages/cliproxyapi.nix { inherit (unstable) cliproxyapi; };
        cpa-usage-keeper = final.callPackage ../packages/cpa-usage-keeper.nix { };
        codex = unstable.codex;
        gemini-cli = unstable.gemini-cli;
        lazygit = unstable.lazygit;
        nerd-fonts = unstable.nerd-fonts;
        linear-cli = final.callPackage ../packages/linear-cli.nix { };
        muse-code = unstable.muse-code;
        ntn = final.callPackage ../packages/ntn.nix { };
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
