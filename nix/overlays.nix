{ nixpkgs-small }:
final: prev: {
  # Opus 5.6 needs Claude Code 2.1.354+; nixos-unstable has 2.1.347. Drop this
  # override (and the nixpkgs-small input) once nixos-unstable catches up.
  claude-code =
    (import nixpkgs-small {
      system = final.stdenv.hostPlatform.system;
      config.allowUnfree = true;
    }).claude-code;

  # OpenShell 0.1.x is the floor. Use nixpkgs' package once it reaches 0.1.0 or
  # newer (any newer version is fine); until then fall back to our 0.1.x binary.
  openshell =
    if prev ? openshell && final.lib.versionAtLeast prev.openshell.version "0.1.0" then
      prev.openshell
    else
      final.callPackage ./pkgs/openshell.nix { };

  # The gateway and its microVM driver are not in nixpkgs. Their version must match the CLI's,
  # because the CLI, gateway and driver speak one protocol; a mismatch fails at evaluation.
  openshell-gateway =
    let
      gateway = final.callPackage ./pkgs/openshell-gateway.nix { };
    in
    assert final.lib.assertMsg (gateway.version == final.openshell.version)
      "openshell-gateway ${gateway.version} must match openshell ${final.openshell.version}; bump nix/pkgs/openshell-gateway.nix";
    gateway;

  # Development microVM helper: policy and subcommands live in openshell/ and nix/pkgs/box.nix.
  box = final.callPackage ./pkgs/box.nix { };

  # Poetry 2.5.3 asks for findpython below 0.9.0, and nixpkgs has 0.9.0, so it does not build. Its tests still run.
  # Drop this override once nixpkgs' poetry builds without it.
  poetry = prev.poetry.overridePythonAttrs (old: {
    pythonRelaxDeps = (old.pythonRelaxDeps or [ ]) ++ [ "findpython" ];
  });

  # Upstream release binary; not in nixpkgs.
  workmux = final.callPackage ./pkgs/workmux.nix { };
}
