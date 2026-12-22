{
  lib,
  autoPatchelfHook,
  fetchurl,
  stdenv,
  stdenvNoCC,
  versionCheckHook,
}:

let
  sources = {
    aarch64-darwin = {
      target = "aarch64-apple-darwin";
      hash = "sha256-cy28qPfYiAReyVlbThLM6u/hPdNk0hrvSwbe9TCkHF4=";
    };
    x86_64-darwin = {
      target = "x86_64-apple-darwin";
      hash = "sha256-KjbHdl1Sa+xqCZIr76kM5R5A/zcm5jHxSY+bsCpYLkk=";
    };
    aarch64-linux = {
      target = "aarch64-unknown-linux-gnu";
      hash = "sha256-4yjIw1o80PHXhDo9AYimiRMwuxyuL3CaodAMFv6e2Do=";
    };
    x86_64-linux = {
      target = "x86_64-unknown-linux-gnu";
      hash = "sha256-XihH3p3fnM8WUHGornsLE+Nmvbw3uhH3awBk9BYNmcQ=";
    };
  };
  source =
    sources.${stdenvNoCC.hostPlatform.system}
      or (throw "linear-cli is not supported on ${stdenvNoCC.hostPlatform.system}");
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "linear-cli";
  version = "4.3.0";

  src = fetchurl {
    url = "https://github.com/schpet/linear-cli/releases/download/v${finalAttrs.version}/linear-${source.target}.tar.xz";
    inherit (source) hash;
  };

  sourceRoot = "linear-${source.target}";

  dontConfigure = true;
  dontBuild = true;

  # The Linux release links against the FHS loader and libgcc_s, which
  # NixOS doesn't provide at those paths.
  nativeBuildInputs = lib.optionals stdenvNoCC.hostPlatform.isLinux [ autoPatchelfHook ];
  buildInputs = lib.optionals stdenvNoCC.hostPlatform.isLinux [ stdenv.cc.cc.lib ];

  installPhase = ''
    runHook preInstall

    install -Dm755 linear $out/bin/linear

    runHook postInstall
  '';

  doInstallCheck = true;
  nativeInstallCheckInputs = [ versionCheckHook ];

  meta = {
    description = "Command-line interface for Linear";
    homepage = "https://github.com/schpet/linear-cli";
    license = lib.licenses.mit;
    mainProgram = "linear";
    platforms = builtins.attrNames sources;
  };
})
