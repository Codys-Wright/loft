{
  description = "Loft test build: the installed desktop's options on this checkout, as runtime drop-ins (build.sh)";

  # THEBATTLESHIP's own nixpkgs and home-manager, so the test build has the
  # same Qt, KDE Frameworks and Mesa as the KWin it runs under.
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/d9479961b0aad699cf4ab2f6b5b4d8751dabeaea";
    home-manager.url = "github:nix-community/home-manager/5f5abf5eb8de62d954232f3797b5bf4505656b91";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";
    loft.url = "path:../..";
    loft.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    {
      nixpkgs,
      home-manager,
      loft,
      ...
    }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };
    in
    {
      packages.${system}.default = import ./package.nix {
        inherit pkgs home-manager loft;
      };
    };
}
