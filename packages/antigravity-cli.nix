# nixpkgs-unstable's antigravity-cli at the release on nixpkgs master,
# which the unstable channel has not reached yet. The package derives
# version and src from passthru.sources, so swapping the JSON is enough.
# sources.json is copied from nixpkgs master. Drop this once unstable
# catches up.
{ antigravity-cli, lib }:

antigravity-cli.overrideAttrs (prevAttrs: {
  passthru = prevAttrs.passthru // {
    sources = lib.importJSON ./antigravity-cli/sources.json;
  };
})
