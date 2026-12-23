# The runtime drop-ins that put the installed Loft units on this checkout, and
# `loft-test-build`, which installs them, checks the shell and goes back.
{
  pkgs,
  home-manager,
  loft,
}:
let
  inherit (pkgs) lib;
  sp = loft.packages.${pkgs.stdenv.hostPlatform.system};

  home =
    (home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      modules = [
        loft.homeManagerModules.default
        {
          home.username = "cody";
          home.homeDirectory = "/home/cody";
          home.stateVersion = "25.05";
          # What the host's own configuration sets, where it reaches a unit
          # (nix-config modules/desktop/loft/loft.nix, hosts/THEBATTLESHIP/
          # cody-desktop.nix). Files in ~/.config/loft stay the installed ones.
          programs.loft = {
            enable = true;
            iconTheme = "MacTahoe-blue";
            qt.enable = true;
            qt.global = true;
            plasma.enable = true;
            plasma.kwinPackage = sp.loft-kwin-patched;
            keyboard.enable = true;
            keyboard.groups = {
              right-ctrl-mod = true;
              mac-screenshots = true;
              symbols = true;
              terminal-cmd-swallow = true;
            };
          };
        }
      ];
    }).config;

  spotify = [
    "LOFT_SPOTIFY_DIR=/home/cody/.local/share/loft/spotify"
    "LOFT_SPOTIFY_CONFIG=/home/cody/.config/loft/spotify.json"
  ];

  list = v: if lib.isList v then v else [ v ];
  text = v: if lib.isBool v then lib.boolToString v else toString v;
  # Set in the installed unit too: emptied first, so none of its values stay.
  resets = [
    "Environment"
    "ExecCondition"
    "ExecStart"
    "ExecStartPre"
    "ExecStartPost"
    "ExecStopPost"
    "ConditionPathExists"
    "OnFailure"
  ];
  section =
    name: attrs:
    "[${name}]\n"
    + lib.concatStrings (
      lib.mapAttrsToList (
        k: v:
        lib.optionalString (lib.elem k resets && k != "OnFailure") "${k}=\n"
        + lib.concatMapStrings (x: "${k}=${text x}\n") (list v)
      ) attrs
    );
  dropIn =
    unit:
    let
      u = home.systemd.user.services.${unit};
      service = u.Service // {
        Environment = u.Service.Environment ++ spotify;
      };
    in
    section "Unit" (
      removeAttrs u.Unit [
        "After"
        "PartOf"
        "Requisite"
      ]
    )
    + section "Service" service;

  units = [
    "loft-plasma-shell"
    "loft-plasma-keys"
    "loft-plasma-launcher"
    "loft-plasma-key@"
    "loft-plasma-fallback"
  ];
  # Plasma's own shell, should it take over: what it undoes, with this build's
  # tools. The installed file's lines are emptied first (its ExecStartPre= are
  # all Loft's; the unit itself has none).
  plasmashell =
    lib.replaceStrings [ "[Service]\n" ] [ "[Service]\nExecCondition=\nExecStartPre=\n" ]
      home.xdg.configFile."systemd/user/plasma-plasmashell.service.d/50-loft.conf".text;

  loftPlasma = lib.findFirst (
    p: lib.getName p == "loft-plasma"
  ) (throw "no loft-plasma in home.packages") home.home.packages;

  files = pkgs.linkFarm "loft-test-build-files" (
    map (u: {
      name = "dropins/${u}.service";
      path = pkgs.writeText "${u}.conf" (dropIn u);
    }) units
    ++ [
      {
        name = "dropins/plasma-plasmashell.service";
        path = pkgs.writeText "plasma-plasmashell.conf" plasmashell;
      }
    ]
    ++ map
      (p: {
        name = "bin/${p.meta.mainProgram or (lib.getName p)}";
        path = lib.getExe p;
      })
      [
        sp.loft
        sp.loft-config
        sp.loft-kwin
        sp.loft-launcher
        loftPlasma
      ]
  );
in
pkgs.writeShellApplication {
  name = "loft-test-build";
  runtimeInputs = [
    pkgs.coreutils
    pkgs.dconf
    pkgs.diffutils
    pkgs.findutils
    pkgs.gawk
    pkgs.gnugrep
    pkgs.gnused
    pkgs.jq
    pkgs.kdePackages.qttools
    pkgs.procps
    pkgs.quickshell
    pkgs.rsync
    pkgs.systemd
    pkgs.util-linux
  ];
  text = lib.replaceStrings [ "@FILES@" "@REV@" ] [ "${files}" (loft.rev or loft.dirtyRev or "unknown") ] (
    lib.readFile ./loft-test-build.sh
  );
  passthru = { inherit files home; };
}
