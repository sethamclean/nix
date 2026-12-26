{
  description = "Seth's package profiles (Codespaces, Ubuntu laptop) and NixOS desktop";
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    # Only claude-code comes from here, until nixos-unstable reaches 2.1.354+ (Opus 5.6).
    nixpkgs-small.url = "github:nixos/nixpkgs/nixos-unstable-small";
    flake-utils.url = "github:numtide/flake-utils";
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    workmux = {
      url = "github:raine/workmux";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    catppuccin = {
      url = "github:catppuccin/nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
  outputs =
    {
      self,
      nixpkgs,
      nixpkgs-small,
      flake-utils,
      lanzaboote,
      workmux,
      catppuccin,
      home-manager,
      ...
    }:
    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
      forEachSystem = flake-utils.lib.eachSystem supportedSystems;
      overlay = import ./nix/overlays.nix { inherit workmux nixpkgs-small; };
      mkPkgs =
        system:
        import nixpkgs {
          inherit system;
          config.allowUnfree = true;
          overlays = [ overlay ];
        };
      mkNixos =
        host:
        nixpkgs.lib.nixosSystem {
          specialArgs = {
            inherit lanzaboote catppuccin overlay;
            userName = "seth";
          };
          modules = [
            ./hosts/common.nix
            host
          ];
        };
    in
    forEachSystem (
      system:
      let
        pkgs = mkPkgs system;
        profiles = import ./nix/profiles.nix { inherit pkgs; };
        mkEnv = name: paths: pkgs.buildEnv { inherit name paths; };
      in
      {
        devShells.default = pkgs.mkShell { buildInputs = profiles.codespace; };

        packages = (import ./nix/pkgs { inherit pkgs; }) // {
          default = mkEnv "packages" profiles.codespace;
          codespace = mkEnv "codespace-packages" profiles.codespace;
          desktop = mkEnv "desktop-packages" profiles.desktop;
          laptop = mkEnv "laptop-packages" profiles.laptop;
          codespace-daemons = mkEnv "codespace-daemons" profiles.daemons;
        };
      }
    )
    // {
      nixosConfigurations.desktop = mkNixos ./hosts/desktop;

      # Ubuntu laptop: home-manager manages only the OpenShell gateway user service.
      # The tools still come from the `laptop` profile (`nix profile`).
      homeConfigurations.laptop = home-manager.lib.homeManagerConfiguration {
        pkgs = mkPkgs "x86_64-linux";
        modules = [ ./hosts/laptop ];
      };
    };
}
