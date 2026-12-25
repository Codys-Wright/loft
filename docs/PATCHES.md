# Patches Loft carries

Each one is rebuilt by hosts, or fetched from loft.cachix.org, whenever nixpkgs moves, so
each needs a reason to stay.

| Patch | What it is for | Plan |
|---|---|---|
| `nix/kwin/unique-script-ids.patch` | KWin reuses the id of an unloaded script, so another program's script can stop Loft's (KWIN.md §4.18) | Send upstream: a plain KWin bug, nothing in it is Loft's. Drop once released |
| `nix/kwin/tile-while-moving-modifier.patch` | Option-drag tiles a window; KWin has Shift hard-coded (KWIN.md §4.6) | Keep; could go upstream as a setting |
| `nix/kwin/client-window-menu-service.patch` | Right-clicking the title bar of an app that draws its own opens Loft's window menu (KWIN.md §4.4) | Keep: only Loft uses it |
| `nix/qt/qtmultimedia-nvidia-vaapi.patch` | Video wallpapers on NVIDIA without copying every frame through the CPU | Keep until Qt exports one layer per plane itself |
| `nix/qt/nvidia-vaapi-driver-no-hang.patch` | A stopped video could freeze the shell | nvidia-vaapi-driver 0.0.19 empties its queue on exit itself: on that update drop that part, and keep the 1 s limit if it is still needed |
| `nix/qt/nvidia-vaapi-driver-get-image.patch` | A crash when the GPU's memory is full | Send upstream |
| `launcher/walker-set-query.patch` | A `!bang` in Spotlight turns into its search | Keep; could go upstream |
| `launcher/walker-instant.patch` | Spotlight's first open is as fast as the next ones (KWIN.md §4.22) | Keep |
| `launcher/elephant-query-order.patch` | Typing fast in Spotlight leaves the results of the whole text, not of an earlier one | Keep; could go upstream |

KWin's are only in `loft-kwin-patched`, which a host runs through
`programs.loft.plasma.kwinPackage`. Loft works on a stock KWin without them.

## Do they still apply?

```sh
nix build .#loft-patches -L                  # the nixpkgs in flake.lock
nix build .#loft-patches -L --keep-going --no-write-lock-file \
  --override-input nixpkgs github:NixOS/nixpkgs/nixos-unstable    # the newest
```

It unpacks and patches the sources and compiles nothing. `.github/workflows/patches.yml` runs
the second one every week.

nixpkgs of 2026-12-16: KWin's and walker's apply. Two need a rebase before an update:
Qt Multimedia 6.12.1 and nvidia-vaapi-driver 0.0.19 (`no-hang`).

## Which nixpkgs

`flake.lock` follows the nixpkgs the hosts run, so the checks and `loft-dev` use the KWin and Qt
people have. A host that sets `inputs.loft.inputs.nixpkgs.follows` ignores it. When the hosts
update, update it here too: `nix flake lock --override-input nixpkgs github:NixOS/nixpkgs/<rev>`.
