{
  description = "Loft — a creative-work desktop: KDE Plasma (KWin) + a Quickshell shell, Liquid Glass, runtime-themeable";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    flake-parts.inputs.nixpkgs-lib.follows = "nixpkgs";
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      imports = [
        ./nix/packages.nix
        ./nix/apps.nix
        ./nix/dev-shell.nix
        ./nix/checks.nix
        ./nix/modules/home.nix
        ./nix/modules/nixos.nix
        ./nix/modules/fans.nix
        ./nix/lock.nix
      ];
      # The macOS keyboard parity table (docs/PLAN.md §5): Loft generates
      # its keybinds and xremap group from it; voyager's nix-darwin config
      # (fleet repo) reads the same data.
      flake.lib.keyboardParity = builtins.fromJSON (builtins.readFile ./cli/loft/keymap/parity.json);
    };
}
