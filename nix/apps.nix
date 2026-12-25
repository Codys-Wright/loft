# nix run github:Codys-Wright/loft            → loft-dev (KDE test session of a checkout)
# nix run .#dev                                → loft-dev (live checkout, hot reload)
# nix run .#dev -- --session NAME              → an isolated, named test session
# nix run .#live [-- stop]                     → the checkout on the real desktop (loft-live)
# nix run .#input / .#shot -- --session NAME … → drive / screenshot it (docs/TESTING.md)
{ lib, ... }:
{
  perSystem =
    { self', ... }:
    let
      app = pkg: description: {
        type = "app";
        program = lib.getExe pkg;
        meta = { inherit description; };
      };
    in
    {
      apps = {
        default = app self'.packages.loft-dev "Run Loft from a checkout in a headless KDE session, with hot reload";
        dev = app self'.packages.loft-dev "Run Loft from a checkout with hot reload";
        safe = app self'.packages.loft-safe "Run a command that can't reach the live desktop (test sessions need it: `safe -- loft-dev …`)";
        live = app self'.packages.loft-live "Run a checkout's Loft on the real desktop in place of the installed one (stop: `live -- stop`)";
        loft = app self'.packages.loft "loft CLI: theme engine + manager (list/current/apply/render/new/install/remove/export; --dev for the dev session)";
        shot = app self'.packages.loft-shot "Screenshot a loft-dev session (crop, zoom, coordinate grid, marks)";
        input = app self'.packages.loft-input "Drive a loft-dev session with a virtual mouse and keyboard";
      };
    };
}
