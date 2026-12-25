# Cutover: Loft on every desktop host (issue #4)

The target is one Loft session on KDE Plasma (KWin) on every desktop host in
[nix-config](https://github.com/Codys-Wright/nix-config). niri is gone from Loft
([#76](https://github.com/Codys-Wright/loft/issues/76)). The audit this page used to hold
(October 2026, niri + Loft) is in its history.

## Hosts

| Host | Hardware | Loft today |
|---|---|---|
| THEBATTLESHIP | RTX 4080 (NVIDIA) + AMD iGPU, 4 monitors | Plasma session. Needs the edits below before its next Loft bump |
| electric | RX 7800 XT (AMD) | Plasma session. Evaluates against Loft `main` as it is |
| nomad, stowaway | T2 MacBook Pro: Intel + Radeon, 2880x1800, battery | not checked on Plasma |

Evaluated on 2026-12-24 with `--override-input loft` at 2c3c1dc; nothing was built or switched.

## Before THEBATTLESHIP takes a new Loft

It still asks Loft for the niri package, so it stops evaluating (`attribute 'niri-loft'
missing`). In nix-config:

- [ ] `hosts/THEBATTLESHIP/cody-desktop.nix`: remove `niriPackage`.
- [ ] `hosts/THEBATTLESHIP/niri-loft.nix`: delete.
- [ ] `hosts/THEBATTLESHIP/THEBATTLESHIP.nix`: drop `den.aspects.THEBATTLESHIP-niri-loft`.

With exactly these three (tried on a scratch copy) it evaluates.

## To check on each host, in a Plasma session

- [ ] **Monitor power-off on NVIDIA** (THEBATTLESHIP). Under niri, turning the monitors off left
  `nvidia-modeset` hung. Whether it happens under KWin is not known; until someone has tried
  it, keep "turn displays off" at never for every account there (Settings → Lock & Sleep,
  `programs.loft.idle.screenOffAfter = null`).
- [ ] An account that isn't the main one, on a shared host.
- [ ] Laptops: suspend and resume, lid, battery estimates, Wi-Fi and Bluetooth, scale 2.

## Gaps on some hosts

- Keyboard backlight (`/sys/class/leds/*kbd_backlight`) has no control in Loft.
- No Intel iGPU stats (the island reads NVIDIA and amdgpu).
- External monitor brightness over DDC/CI needs `hardware.i2c.enable` in nix-config.
- The Touch Bar isn't driven by Loft.
