{
  lib,
  stdenv,
  fetchurl,
  installShellFiles,
}:
# workmux from the upstream release binaries (static on Linux). Its flake has no binary
# cache for our nixpkgs, so using it compiled workmux after every lock update.
#
# To bump: change `version`, then replace each hash with the SRI form of the matching
# https://github.com/raine/workmux/releases/download/v<version>/workmux-<target>.sha256
# (`nix hash convert --hash-algo sha256 --from base16 --to sri <hex>`).
let
  version = "0.1.290";
  sources = {
    x86_64-linux = {
      target = "linux-amd64";
      hash = "sha256-xvw6meyJk2dO+0csPMe7NtXaardo3g2RqDiAAQARCk0=";
    };
    aarch64-linux = {
      target = "linux-arm64";
      hash = "sha256-fXGf0lnF5xHqkawouYJ2IaqbpLu+k5JULPpjn9my7JA=";
    };
    aarch64-darwin = {
      target = "darwin-arm64";
      hash = "sha256-UdoZk4gVKjVwJQSDKWR3XNBA4QpE0kAIQS4aXq9Vx9c=";
    };
  };
  source =
    sources.${stdenv.hostPlatform.system}
      or (throw "workmux: no upstream binary for ${stdenv.hostPlatform.system}");
in
stdenv.mkDerivation {
  pname = "workmux";
  inherit version;

  src = fetchurl {
    url = "https://github.com/raine/workmux/releases/download/v${version}/workmux-${source.target}.tar.gz";
    inherit (source) hash;
  };

  sourceRoot = ".";
  nativeBuildInputs = [ installShellFiles ];
  dontStrip = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 workmux $out/bin/workmux
    runHook postInstall
  '';

  postInstall = lib.optionalString (stdenv.buildPlatform.canExecute stdenv.hostPlatform) ''
    export HOME=$TMPDIR
    installShellCompletion --cmd workmux \
      --bash <($out/bin/workmux completions bash) \
      --fish <($out/bin/workmux completions fish) \
      --zsh <($out/bin/workmux completions zsh)
  '';

  meta = {
    changelog = "https://github.com/raine/workmux/releases/tag/v${version}";
    description = "Git worktrees and tmux windows for parallel development";
    homepage = "https://github.com/raine/workmux";
    license = lib.licenses.mit;
    mainProgram = "workmux";
    platforms = builtins.attrNames sources;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
