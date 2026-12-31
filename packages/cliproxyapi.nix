# nixpkgs-unstable's cliproxyapi at a newer release. Its Claude cloaking
# pins a Claude Code version baseline; models that need a newer client
# (Fable 5.2 needs 2.1.290+) are refused until the baseline is bumped.
# v8.1.37 sends 2.1.354. Drop this once unstable catches up.
#
# The patch limits /muse-code/models to models a Meta credential serves.
# Upstream lists every provider's models there, so the Muse CLI's picker
# shows GPT, Claude and Gemini too. Keep it while the hub serves Muse.
#
# The soonest-reset patch is based on closed upstream PR #7206, rebased onto
# v8.1.37. It adds `routing.strategy = "soonest-reset"`: spend the account whose weekly
# window resets first, so its quota is not lost at the reset. Rebase it on
# each bump; drop it if upstream adds equivalent routing.
# https://github.com/router-for-me/CLIProxyAPI/pull/7206
#
# The daybreak-accounts patch adds CLIPROXYAPI_DAYBREAK_ACCOUNTS: requests
# for a Daybreak access program use only the Codex accounts it lists,
# since OpenAI refuses the others with a 403. It applies on top of
# soonest-reset. Drop it once upstream routes by access program.
# https://github.com/router-for-me/CLIProxyAPI/pull/9383
{
  cliproxyapi,
  fetchFromGitHub,
}:

cliproxyapi.overrideAttrs (
  finalAttrs: prevAttrs: {
    version = "8.1.37";

    src = fetchFromGitHub {
      owner = "router-for-me";
      repo = "CLIProxyAPI";
      tag = "v${finalAttrs.version}";
      hash = "sha256-n90NfraLyOCEDotLa46YsgDRjtdFd9+BRGrRn1OQk2g=";
    };

    vendorHash = "sha256-0Z+YLc70yYGHhsEqqLoHCsZe5n9lIFLiRQ+yzejqDfg=";

    patches = (prevAttrs.patches or [ ]) ++ [
      ../patches/cliproxyapi-muse-catalog-meta-only.patch
      ../patches/cliproxyapi-soonest-reset-routing.patch
      ../patches/cliproxyapi-daybreak-accounts.patch
    ];
  }
)
