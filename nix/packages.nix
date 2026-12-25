# Loft packages.
#
#   loft                   the CLI: theme engine (render) + manager (cli/loft)
#   loft-themes-builtin    the built-in packs, rendered by that same CLI
#   loft-shell             the Quickshell shell (./src) with its runtime deps on PATH
#   loft-dev               a KDE session (KWin nested in a headless host), loading QML,
#                          templates and themes from a checkout so everything hot-reloads
#   loft-safe              runs a command that can't reach the live desktop (its buses,
#                          Wayland, X); loft-dev refuses to start without it
#   loft-config            desktop settings (crates/loft-config): spaces, window rules,
#                          keyboard shortcut changes
#   loft-appmenu           global menu daemon (crates/loft-appmenu): AppMenu registrar
#                          + DBusMenu / org.gtk.Menus reader for the bar
#   loft-sleep             sleep watcher (crates/loft-sleep): Bluetooth off before
#                          sleep, back on after (user service, programs.loft)
#   loft-input             test driver (crates/loft-input): loft-input (virtual
#                          mouse + keyboard) and loft-shot (screenshots), see
#                          docs/TESTING.md
#   loft-pointer           Auto Scroll for scrolling capture (the same crate):
#                          pointer motion + wheel notches over the capture area
#   loft-kdecoration       Loft's KWin decoration plugin (kdecoration/, dev.loft.decoration)
#   loft-kwin-decoration   selects it and macOS's button order (GTK follows) in kwinrc while
#                          Loft runs in Plasma, reverts after
#   loft-kwin-patched      KWin + nix/kwin/tile-while-moving-modifier.patch (kwinrc
#                          [Windows] TileWhileMovingModifier: Option-drag tiles)
#                          + nix/kwin/client-window-menu-service.patch ([Windows]
#                          ClientWindowMenuService: apps' own window menus → Loft)
#                          + nix/kwin/unique-script-ids.patch (a KWin script id is
#                          never handed out twice, so kdotool can't stop Loft's)
#   loft-kwin-tile-modifier  sets that key while Loft runs in Plasma, reverts after
#   loft-kwin-window-menu  the same for ClientWindowMenuService
#
{ lib, ... }:
{
  perSystem =
    { pkgs, self', ... }:
    let
      # Programs the shell calls at runtime.
      runtimeDeps = with pkgs; [
        quickshell
        gawk # System Monitor: processes (/proc/<pid>/stat)
        gnugrep # System Monitor: hwmon sensors
        iproute2 # Network: local addresses (ip -j addr)
        librespeed-cli # Network: speed test (on demand)
        pipewire # pw-metadata: per-app output (Sound mixer)
        ddcutil # Control Center → Display: external monitor brightness (DDC/CI)
        brightnessctl # Control Center → Display: laptop backlight
        # nmcli (Wi-Fi details, VPNs) and busctl (Bluetooth RSSI) come from the
        # system's NetworkManager / systemd, matching the running daemons.
        # Capture: crop/GIF/trim/mic track, clipboard, annotate.
        ffmpeg # also Utilities → Media Tools (compress, GIF, watermark, audio)
        imagemagick # Utilities → Media Tools: convert / watermark images (png, jpg, webp, avif)
        satty
        # Text from screen: English OCR (add languages with
        # tesseract.override { enableLanguages = [ … ]; }) and QR codes.
        (tesseract.override { enableLanguages = [ "eng" ]; })
        (zbar.override {
          enableVideo = false;
          withXorg = false;
          enableDbus = false;
        })
        self'.packages.loft-walker # Spotlight launcher (frontend)
        self'.packages.loft-elephant # launcher data providers
        jq
        coreutils
        cliphist # Clipboard history (recorder + store)
        wl-clipboard # wl-copy / wl-paste: clipboard history, plain-text paste, Clean URL
        xdg-utils # Shelf: open parked files and links
        inotify-tools # dev loop: reload after a failed reload (devtools/ReloadToast); dock folders live
        glib # gio: the dock's Trash (gio trash, empty) and trash:/// · gdbus: Show in Files
      ];

      # The CLI's own tree: Python package + templates + built-in packs/schema,
      # the built-in v2 pack (packs/loft) and the facet schemas.
      cliSrc = lib.fileset.toSource {
        root = ../.;
        fileset = lib.fileset.unions [
          ../cli
          ../templates
          ../themes
          ../packs
          ../schemas
          ../spicetify
        ];
      };

      # Fonts the shell loads directly (FontLoader), so it looks the same on
      # any machine regardless of installed fonts.
      uiFont = "${pkgs.inter}/share/fonts/truetype/InterVariable.ttf";
      iconFont = "${pkgs.nerd-fonts.symbols-only}/share/fonts/truetype/NerdFonts/Symbols/SymbolsNerdFont-Regular.ttf";

      # QtMultimedia for the shell (video wallpapers, camera mirror): stock,
      # plus fixes so VAAPI frames reach the GPU textures without a copy on
      # NVIDIA, without hangs (qtmultimedia-loft below).
      qtMultimedia = self'.packages.qtmultimedia-loft;

      # QML modules imported lock designs (qylock / SDDM themes) expect, so they
      # load without a desktop session providing them.
      lockQmlPath = lib.concatMapStringsSep ":" (p: "${p}/lib/qt-6/qml") [
        pkgs.kdePackages.qt5compat
        qtMultimedia
        pkgs.kdePackages.sddm.unwrapped
      ];

      # QtMultimedia's plugins for video wallpapers and the camera mirror (its
      # QML is in lockQmlPath). Video decodes on the GPU through VA-API (Mesa,
      # or nvidia-vaapi-driver on NVIDIA) and reaches the scene graph without
      # a copy (qtmultimedia-loft). Stock Qt can't export nvidia-vaapi-driver's
      # surfaces, so it copied every frame back through vaGetImage on the GUI
      # thread, which also segfaulted (nvGetImage) under VRAM pressure. Vulkan
      # decoding (lighter on VRAM) has no zero-copy path in Qt 6.11: its frames
      # are downloaded too (5K: ~37 % of the GUI thread per video), and CUDA
      # likewise. No VA-API driver: Qt decodes in software, off the GUI
      # thread. An explicit QT_FFMPEG_DECODING_HW_DEVICE_TYPES wins.
      qtMultimediaEnv = ''
        export QT_PLUGIN_PATH="${qtMultimedia}/lib/qt-6/plugins''${QT_PLUGIN_PATH:+:$QT_PLUGIN_PATH}"
        export QT_FFMPEG_DECODING_HW_DEVICE_TYPES="''${QT_FFMPEG_DECODING_HW_DEVICE_TYPES:-vaapi}"
        export LOFT_QT_VAAPI_ZERO_COPY=1
        # nvidia-vaapi-driver-loft ahead of the system's drivers (libva takes
        # the first match per name, so Mesa's still come from the system).
        export LIBVA_DRIVERS_PATH="${self'.packages.nvidia-vaapi-driver-loft}/lib/dri:''${LIBVA_DRIVERS_PATH:-/run/opengl-driver/lib/dri}"
        # nvidia-vaapi-driver keeps exported frames it no longer uses, up to
        # VRAM/64 (256 MB on a 16 GB card); a wallpaper never asks for them
        # again. Off: −150 MB steady and −330 MB at start per 5120x1440 video,
        # same CPU (docs/TESTING.md, measured on THEBATTLESHIP).
        export NVD_MAX_DETACHED_BACKING_IMAGES="''${NVD_MAX_DETACHED_BACKING_IMAGES:-0}"
      '';

      python = pkgs.python3.withPackages (ps: [ ps.jsonschema ]);

      builtinRendered = self'.packages.loft-themes-builtin;

      # The state dir the shell and `loft`
      # agree on, seeded with the default theme from the store. Without an
      # explicit state dir, studio-linux's (Loft's old name) moves here first.
      seedState = ''
        if [ -z "''${LOFT_STATE_DIR:-}" ]; then
          ${lib.getExe self'.packages.loft-migrate} || true
        fi
        state="''${LOFT_STATE_DIR:-''${XDG_STATE_HOME:-$HOME/.local/state}/loft}"
        export LOFT_STATE_DIR="$state"
        mkdir -p "$state"
        [ -e "$state/current" ] || ln -sfn ${builtinRendered}/default "$state/current"
      '';
    in
    {
      packages = {
        loft-shell = pkgs.writeShellApplication {
          name = "loft-shell";
          runtimeInputs = runtimeDeps ++ [
            self'.packages.loft
            self'.packages.loft-config
            self'.packages.loft-appmenu
            self'.packages.loft-kwin # the KWin backend (src/services/KWin.qml)
            self'.packages.loft-sleep # Settings → Everyday: `loft-sleep status`
            self'.packages.loft-pointer # scrolling capture → Auto
          ];
          text = ''
            if [ -z "''${LOFT_THEME_FILE:-}" ]; then
              ${seedState}
              export LOFT_THEME_FILE="$state/current/theme.json"
            fi
            export LOFT_UI_FONT="${uiFont}" LOFT_ICON_FONT="${iconFont}"
            # Island timers ring with the freedesktop alarm.
            export LOFT_ALARM_SOUND="''${LOFT_ALARM_SOUND:-${pkgs.sound-theme-freedesktop}/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga}"
            # Settings → Lock Screen → Preview (src/lock/Lock.qml).
            export LOFT_LOCK_DIR="${self'.packages.loft-plasma-lockscreen}/share/plasma/shells/dev.loft.desktop/contents/lockscreen"
            export QML_IMPORT_PATH="${lockQmlPath}''${QML_IMPORT_PATH:+:$QML_IMPORT_PATH}"
            ${qtMultimediaEnv}
            # LOFT_SHELL_SRC runs the QML from a checkout instead (hot reload);
            # the CLI's IPC hooks must target the same path.
            src="''${LOFT_SHELL_SRC:-${../src}}"
            export LOFT_SHELL_PATH="$src"
            # An app folder that isn't there yet is never watched: on a new
            # account, no app installed for the user would show until the next login.
            mkdir -p "''${XDG_DATA_HOME:-$HOME/.local/share}/applications" || true
            exec quickshell --path "$src" "$@"
          '';
        };

        # QtMultimedia with nix/qt/qtmultimedia-nvidia-vaapi.patch, for video
        # wallpapers on NVIDIA (nvidia-vaapi-driver):
        #  - Qt exports decoded VAAPI surfaces as one composed layer, which the
        #    driver refuses ("vaExportSurfaceHandle failed"); Qt then copies
        #    every frame back to the CPU (vaGetImage) on the GUI thread, ~40 ms
        #    per 5K frame. The patch falls back to one layer per plane, so
        #    NVDEC frames are imported as EGL images (zero copy).
        #  - hardware decoders get one thread instead of frame threads, with
        #    which the driver now and then loses a surface and the GUI thread
        #    waits forever (waitSurfaceResolved).
        qtmultimedia-loft = pkgs.kdePackages.qtmultimedia.overrideAttrs (old: {
          pname = "qtmultimedia-loft";
          patches = (old.patches or [ ]) ++ [ ./qt/qtmultimedia-nvidia-vaapi.patch ];
        });

        # nvidia-vaapi-driver + nix/qt/nvidia-vaapi-driver-*.patch, for the
        # shell only (qtMultimediaEnv):
        #  - no-hang: a decoder torn down with frames still queued (a
        #    wallpaper player stopping) left them "resolving" forever, and
        #    exporting one on the GUI thread (vaExportSurfaceHandle →
        #    waitSurfaceResolved) froze the whole shell. The resolve thread
        #    now releases its queue on exit, and the wait gives up after 1 s.
        #  - get-image: with VRAM full a surface gets no backing image; its
        #    export fails, Qt falls back to copying the frame (vaGetImage),
        #    and nvGetImage read through the NULL backing image: the shell
        #    segfaulted (THEBATTLESHIP 2026-11-28, a game holding 8.6 GB).
        #    It now returns an error and the frame is dropped.
        nvidia-vaapi-driver-loft = pkgs.nvidia-vaapi-driver.overrideAttrs (old: {
          pname = "nvidia-vaapi-driver-loft";
          patches = (old.patches or [ ]) ++ [
            ./qt/nvidia-vaapi-driver-no-hang.patch
            ./qt/nvidia-vaapi-driver-get-image.patch
          ];
        });

        loft-dev = pkgs.writeShellApplication {
          name = "loft-dev";
          runtimeInputs = runtimeDeps ++ [
            self'.packages.loft-launcher
            self'.packages.loft
            self'.packages.loft-config
            self'.packages.loft-appmenu
            self'.packages.loft-sleep
            self'.packages.loft-input # loft-input / loft-shot inside the session
            self'.packages.loft-live # `loft-dev live …`
            self'.packages.loft-shell # the session's shell
            pkgs.dbus # the session's private bus
            pkgs.bubblewrap # the session's PID namespace
            pkgs.util-linux # flock: whether a session runs
            pkgs.wireplumber # with pipewire: the session's private PipeWire
          ];
          text =
            builtins.replaceStrings
              [
                "@LOFT@"
                "@PYTHON@"
                "@UI_FONT@"
                "@ICON_FONT@"
                "@LOCK_QML_PATH@"
                "@QT_MM_PLUGINS@"
                "@SWAY@"
                "@LIVE_GUARD@"
              ]
              [
                (lib.getExe self'.packages.loft)
                "${python}/bin/python3"
                uiFont
                iconFont
                lockQmlPath
                "${qtMultimedia}/lib/qt-6/plugins"
                (lib.getExe' pkgs.sway-unwrapped "sway")
                "${./dev/live-guard.sh}"
              ]
              (builtins.readFile ./dev/loft-dev.sh);
        };

        # Runs a command where the live desktop's buses and displays aren't there.
        loft-safe = pkgs.writeShellApplication {
          name = "loft-safe";
          runtimeInputs = [ pkgs.bubblewrap ];
          text = builtins.readFile ./dev/loft-safe.sh;
        };

        # The checkout on the real desktop (nix/dev/loft-live.sh): the installed
        # shell and launcher stand down while it runs.
        loft-live = pkgs.writeShellApplication {
          name = "loft-live";
          runtimeInputs = runtimeDeps ++ [
            self'.packages.loft-launcher
            self'.packages.loft
            self'.packages.loft-config
            self'.packages.loft-appmenu
            self'.packages.loft-kwin # the KWin backend, on Plasma
          ];
          text =
            builtins.replaceStrings
              [
                "@PYTHON@"
                "@UI_FONT@"
                "@ICON_FONT@"
                "@LOCK_QML_PATH@"
                "@QT_MM_PLUGINS@"
              ]
              [
                "${python}/bin/python3"
                uiFont
                iconFont
                lockQmlPath
                "${qtMultimedia}/lib/qt-6/plugins"
              ]
              (builtins.readFile ./dev/loft-live.sh);
        };

        # The keyboard layer by hand (programs.loft.keyboard runs it as a
        # service): `loft keys xremap` renders Loft's keymap (cli/loft/keys.py)
        # and xremap follows it. `--dual-role-only`: just Esc / Caps tap =
        # Escape, hold = the window-manager key — what a nested dev session
        # wants, since inside another desktop xremap can't tell which app is
        # focused. Needs read access to /dev/input and /dev/uinput (the input
        # + uinput groups).
        loft-keys = pkgs.writeShellApplication {
          name = "loft-keys";
          text = ''
            loft=${lib.getExe self'.packages.loft}
            if [ "''${1:-}" = "--dual-role-only" ]; then
              cfg="''${XDG_RUNTIME_DIR:-/tmp}/loft-keys-dual.json"
              "$loft" keys render --group dual-role --out "$cfg"
              exec ${pkgs.xremap}/bin/xremap --watch=device --mouse "$cfg"
            fi
            "$loft" keys xremap
            cfg="''${LOFT_STATE_DIR:-''${XDG_STATE_HOME:-$HOME/.local/state}/loft}/xremap/config.json"
            exec ${pkgs.xremap.kde}/bin/xremap --watch=config,device --mouse "$cfg"
          '';
        };

        # DuckDuckGo-style !bangs for Spotlight: unduck's bang list
        # (github.com/T3-Content/unduck) → bangs.json, the data of the `bangs`
        # elephant provider (launcher/elephant-bangs). Pinned; bump rev + hash
        # to refresh the list (launcher/bangs.py adds a few Nix engines).
        loft-bangs =
          let
            unduck = pkgs.fetchFromGitHub {
              owner = "T3-Content";
              repo = "unduck";
              rev = "c1b821de0ffa286cfd964817d1918c5e90545db4";
              hash = "sha256-w1a5a51uJ2ehzi2ehMh5VIMDBRAjjUz35cA8yi+gBd4=";
            };
          in
          pkgs.runCommand "loft-bangs" { nativeBuildInputs = [ pkgs.python3 ]; } ''
            mkdir -p $out
            python3 ${../launcher/bangs.py} ${unduck}/src/bang.ts $out/bangs.json
          '';

        # elephant with the `bangs` provider (!bangs, Quicklinks, the default
        # engine) built in its own provider tree: Go plugins only load into
        # the exact binary (toolchain + dependency versions) they were built
        # with, so the provider is built by elephant's own derivation.
        # The calculator (math, units, currencies, time zones) and commands
        # (system, Settings pages, window actions, script commands, "?" help)
        # providers are built the same way; their Go tests run here too.
        # elephant-query-order.patch: results follow the last text typed.
        loft-elephant = pkgs.elephant.overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [ ../launcher/elephant-query-order.patch ];
          postPatch = (old.postPatch or "") + ''
            for p in bangs calculator commands; do
              cp -r ${../launcher}/elephant-$p internal/providers/$p
              chmod -R u+w internal/providers/$p
            done
          '';
          postBuild = (old.postBuild or "") + ''
            HOME=$TMPDIR XDG_CACHE_HOME=$TMPDIR/cache XDG_DATA_HOME=$TMPDIR/data \
              LOFT_BUILTIN_SCRIPTS=${../launcher/scripts} PATH=${pkgs.libqalculate}/bin:$PATH \
              go test ./internal/comm ./internal/providers/bangs ./internal/providers/calculator ./internal/providers/commands
          '';
        });

        # walker + launcher/walker-set-query.patch: lets an elephant provider
        # replace the query text — how a !bang becomes a sub-search scope.
        # + launcher/walker-instant.patch: the service connects to elephant
        # and builds its window (renderer, styles, fonts) hidden at start, so
        # the first open is as quick as the others (docs/KWIN.md §4.22).
        loft-walker = pkgs.walker.overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [
            ../launcher/walker-set-query.patch
            ../launcher/walker-instant.patch
          ];
        });

        loft-launcher = pkgs.writeShellApplication {
          name = "loft-launcher";
          runtimeInputs = [
            self'.packages.loft-walker
            self'.packages.loft-elephant
            self'.packages.loft # script commands (Toggle Dark Mode)
            self'.packages.loft-kwin # window commands under KDE (`loft-kwin send`)
            pkgs.libnotify # script commands: banners (notify-send)
            pkgs.glib # Empty Trash (gio trash)
            pkgs.wl-clipboard # calculator / scripts: copy
            pkgs.iproute2 # Copy Wi-Fi IP
            pkgs.xdg-utils # script commands: edit / show in folder
            pkgs.quickshell # opens Settings → Spotlight (Create Quicklink)
            pkgs.jq
            pkgs.coreutils
          ];
          text =
            builtins.replaceStrings
              [ "@LAUNCHER@" "@LAYERSHELL@" "@BANGS@" "@SHELL@" ]
              [
                "${../launcher}"
                "${pkgs.gtk4-layer-shell}/lib/libgtk4-layer-shell.so"
                "${self'.packages.loft-bangs}/bangs.json"
                "${../src}"
              ]
              (builtins.readFile ../launcher/loft-launcher.sh);
        };

        # One renderer for runtime and build time (Python stdlib + jsonschema):
        # `loft theme render` here is what builds loft-themes-builtin.
        loft = pkgs.stdenvNoCC.mkDerivation {
          pname = "loft";
          version = "0.1.0";
          src = cliSrc;
          nativeBuildInputs = [ pkgs.makeWrapper ];
          dontBuild = true;
          installPhase = ''
            mkdir -p $out/share/loft $out/bin
            cp -r cli templates themes packs schemas spicetify $out/share/loft/
            # Utilities + Media Tools: Spotlight finds them; "Open With" in any file manager.
            install -Dm644 -t $out/share/applications ${../applications}/*.desktop
            # Reload hooks call quickshell; installs and importers use git;
            # the qylock importer samples (video) backgrounds with ffmpeg, whose
            # libraries Quickshell's closure already carries. The user's own
            # (newer) ones win on PATH.
            makeWrapper ${python}/bin/python3 $out/bin/loft \
              --add-flags "-B $out/share/loft/cli/loft" \
              --set-default LOFT_SHELL_PATH ${../src} \
              --suffix PATH : ${
                lib.makeBinPath [
                  pkgs.quickshell
                  self'.packages.loft-config # `loft windows …`
                  pkgs.git
                  pkgs.ffmpeg-headless
                  pkgs.imagemagick # loft media convert / watermark; `loft mcp` downscales screenshots
                  pkgs.wl-clipboard # `loft mcp`: the clipboard tools
                  pkgs.systemd # busctl: `loft keys kwin`, `loft qt global`'s KConfig notifications
                ]
              }
          '';
          meta.mainProgram = "loft";
        };

        # Spotify themed by Loft (cli/loft/spotify.py, programs.loft.spotify):
        # spicetify-themes' `text` theme (MIT), the theme Cozytile uses, whose
        # color.ini Loft merges the active theme's scheme into …
        loft-spicetify-text = pkgs.fetchFromGitHub {
          owner = "spicetify";
          repo = "spicetify-themes";
          rev = "c432012478e1f2e2ffccca8e943e188af40d6190";
          sparseCheckout = [ "text" ];
          hash = "sha256-mg/iVr8JVlfNlCALqzY45PrFDu2A5EqvLgkdC+zCpe4=";
          postFetch = ''
            mv $out/text $TMPDIR/text
            rm -rf $out
            mkdir -p $out
            cp $TMPDIR/text/{user.css,color.ini,README.md} $out/
          '';
        };

        # … and the Marketplace custom app (MIT), its prebuilt `dist` branch.
        loft-spicetify-marketplace = pkgs.fetchFromGitHub {
          owner = "spicetify";
          repo = "spicetify-marketplace";
          rev = "3b4a4836e3fac8bac93a5c0490fd9ebc3d76600b";
          hash = "sha256-tQhN0Wl4S1zqShvFHILbtZSPvDbi4EZYzAQLh3FGVQg=";
        };

        # Built-in packs rendered at build time: <name>/{theme.json,gtk.css,…}
        # plus the `default` alias. Sessions seed `current` from here.
        loft-themes-builtin = pkgs.runCommand "loft-themes-builtin" { } ''
          mkdir -p $out
          for pack in ${cliSrc}/themes/*/; do
            pack="''${pack%/}"
            [ -L "$pack" ] && continue
            LOFT_THEME_INDEX=none ${lib.getExe self'.packages.loft} theme render "$pack" "$out/$(basename "$pack")"
          done
          ln -s "$(readlink ${cliSrc}/themes/default)" $out/default
        '';

        # What Settings → Keyboard Shortcuts, Window Rules and Spaces write, and
        # loft-kwin and `loft keys kwin` apply.
        loft-config = pkgs.rustPlatform.buildRustPackage {
          pname = "loft-config";
          version = "0.1.0";
          src = lib.fileset.toSource {
            root = ../.;
            fileset = lib.fileset.unions [
              ../Cargo.toml
              ../Cargo.lock
              ../crates
              # Compiled in: the built-in spaces and shortcuts. The rest is
              # for the tests: display roles, space instances.
              ../spaces
              ../tests/fixtures/wallsets
              ../tests/fixtures/spaces
              ../shortcuts
            ];
          };
          cargoLock.lockFile = ../Cargo.lock;
          cargoBuildFlags = [
            "-p"
            "loft-config"
          ];
          cargoTestFlags = [
            "-p"
            "loft-config"
          ];
          meta.mainProgram = "loft-config";
        };

        # Global menu daemon for the bar (src/services/AppMenu.qml runs it).
        loft-appmenu = pkgs.rustPlatform.buildRustPackage {
          pname = "loft-appmenu";
          version = "0.1.0";
          src = lib.fileset.toSource {
            root = ../.;
            fileset = lib.fileset.unions [
              ../Cargo.toml
              ../Cargo.lock
              ../crates
            ];
          };
          cargoLock.lockFile = ../Cargo.lock;
          cargoBuildFlags = [
            "-p"
            "loft-appmenu"
          ];
          cargoTestFlags = [
            "-p"
            "loft-appmenu"
          ];
          meta.mainProgram = "loft-appmenu";
        };

        # Loft's KWin backend (crates/loft-kwin): the shell runs it in a KWin
        # session (src/services/KWin.qml); it loads the loft-bridge KWin script.
        loft-kwin = pkgs.rustPlatform.buildRustPackage {
          pname = "loft-kwin";
          version = "0.1.0";
          src = lib.fileset.toSource {
            root = ../.;
            fileset = lib.fileset.unions [
              ../Cargo.toml
              ../Cargo.lock
              ../crates
            ];
          };
          cargoLock.lockFile = ../Cargo.lock;
          cargoBuildFlags = [
            "-p"
            "loft-kwin"
          ];
          cargoTestFlags = [
            "-p"
            "loft-kwin"
          ];
          # tests/single_owner.rs: a bus of its own.
          nativeCheckInputs = [ pkgs.dbus ];
          # Display identities spell the EDID vendor out.
          # `loft-kwin displays` runs kscreen-doctor: the system's (it
          # matches the running KWin) when on PATH, else libkscreen's.
          # `loft-kwin input` (src/input.rs) runs kreadconfig6 / kwriteconfig6
          # on kxkbrc and kcminputrc: the system's first, else kconfig's.
          # `loft-kwin record` (src/record.rs) runs gst-launch-1.0 on KWin's
          # PipeWire screencast node: pipewiresrc (pipewire), videorate /
          # videoconvert / videoscale (base), x264enc (ugly), h264parse (bad), mp4mux /
          # pulsesrc (good), avenc_aac (libav). Only these plugins, so the
          # system's GStreamer set stays out.
          nativeBuildInputs = [ pkgs.makeWrapper ];
          postInstall =
            let
              gst = pkgs.gst_all_1;
              plugins = lib.makeSearchPathOutput "lib" "lib/gstreamer-1.0" [
                gst.gstreamer
                gst.gst-plugins-base
                gst.gst-plugins-good
                gst.gst-plugins-ugly
                gst.gst-plugins-bad
                gst.gst-libav
                pkgs.pipewire
              ];
            in
            ''
              wrapProgram $out/bin/loft-kwin --set-default LOFT_PNP_IDS ${pkgs.hwdata}/share/hwdata/pnp.ids \
                --prefix PATH : ${lib.getBin gst.gstreamer}/bin \
                --set GST_PLUGIN_SYSTEM_PATH_1_0 ${plugins} \
                --unset GST_PLUGIN_PATH --unset GST_PLUGIN_PATH_1_0 \
                --suffix PATH : ${pkgs.kdePackages.libkscreen}/bin \
                --suffix PATH : ${lib.getBin pkgs.kdePackages.kconfig}/bin
            '';
          meta.mainProgram = "loft-kwin";
        };

        # Bluetooth off during sleep (crates/loft-sleep): a user service
        # (programs.loft) listening for logind's PrepareForSleep.
        loft-sleep = pkgs.rustPlatform.buildRustPackage {
          pname = "loft-sleep";
          version = "0.1.0";
          src = lib.fileset.toSource {
            root = ../.;
            fileset = lib.fileset.unions [
              ../Cargo.toml
              ../Cargo.lock
              ../crates
            ];
          };
          cargoLock.lockFile = ../Cargo.lock;
          cargoBuildFlags = [
            "-p"
            "loft-sleep"
          ];
          cargoTestFlags = [
            "-p"
            "loft-sleep"
          ];
          meta.mainProgram = "loft-sleep";
        };

        # Test driver for agents (crates/loft-input): `loft-input` — a
        # virtual mouse + keyboard for a session (Wayland virtual-pointer /
        # virtual-keyboard) — and `loft-shot` —
        # screenshots with crop/zoom/grid/marks in global coordinates.
        # See docs/TESTING.md.
        loft-input = pkgs.rustPlatform.buildRustPackage {
          pname = "loft-input";
          version = "0.1.0";
          src = lib.fileset.toSource {
            root = ../.;
            fileset = lib.fileset.unions [
              ../Cargo.toml
              ../Cargo.lock
              ../crates
            ];
          };
          cargoLock.lockFile = ../Cargo.lock;
          cargoBuildFlags = [
            "-p"
            "loft-input"
          ];
          cargoTestFlags = [
            "-p"
            "loft-input"
          ];
          nativeBuildInputs = [ pkgs.makeWrapper ];
          postInstall = ''
            for b in loft-input loft-shot; do
              wrapProgram $out/bin/$b --prefix PATH : ${
                lib.makeBinPath [
                  pkgs.grim
                ]
              }
            done
          '';
          meta.mainProgram = "loft-input";
        };

        # Auto Scroll for scrolling capture: `loft capture scroll` runs
        # `loft-pointer scroll` after the user presses Auto in the HUD. Just
        # that binary (its tests run in loft-input).
        loft-pointer = self'.packages.loft-input.overrideAttrs (old: {
          pname = "loft-pointer";
          doCheck = false;
          postInstall = ''
            rm $out/bin/loft-input $out/bin/loft-shot
          '';
          meta = old.meta // {
            mainProgram = "loft-pointer";
          };
        });

        # Screenshot a session: `nix run .#shot -- out.png` (the dev session),
        # `nix run .#shot -- --session NAME --grid --max 1600`. Same package.
        loft-shot = self'.packages.loft-input.overrideAttrs (old: {
          meta = old.meta // {
            mainProgram = "loft-shot";
          };
        });

        # Loft's KWin decoration (kdecoration/, docs/KWIN.md §4.4): macOS
        # Tahoe's title bar, light or dark with the theme (kdecoration.ini).
        # KWin finds it on QT_PLUGIN_PATH (the NixOS module puts it in the
        # system profile); loft-kwin-decoration selects it while Loft runs.
        loft-kdecoration = pkgs.stdenv.mkDerivation {
          pname = "loft-kdecoration";
          version = "0.1.0";
          src = lib.fileset.toSource {
            root = ../kdecoration;
            fileset = ../kdecoration;
          };
          nativeBuildInputs = [ pkgs.cmake ];
          buildInputs = with pkgs.kdePackages; [
            qtbase
            kcoreaddons
            kdecoration
          ];
          # A plugin, not an app: nothing to wrap.
          dontWrapQtApps = true;
          doCheck = true; # config-test: the INI parser
          meta = {
            description = "Loft's KWin window decoration (dev.loft.decoration)";
            platforms = lib.platforms.linux;
          };
        };

        # KWin + nix/kwin/tile-while-moving-modifier.patch: a kwinrc key
        # [Windows] TileWhileMovingModifier=Shift|Alt|Ctrl|Meta for the key
        # that, held while dragging a window, tiles it (stock: Shift, hard-
        # coded). Default Shift, so it behaves like stock until the key is set.
        # Only KWin rebuilds: nothing in Plasma depends on this package, the
        # session runs it through programs.loft.plasma.kwinPackage
        # (docs/KWIN.md §4.6).
        # + nix/kwin/client-window-menu-service.patch: kwinrc [Windows]
        # ClientWindowMenuService; when set, a window menu that an app with
        # its own title bar asks for (GTK / libadwaita, Chromium, X11's
        # _GTK_SHOW_WINDOW_MENU) goes to that D-Bus service (Loft's
        # dev.loft.KWinBridge), falling back to KWin's menu (docs/KWIN.md §4.4).
        # + nix/kwin/unique-script-ids.patch: script ids (/Scripting/Script<id>)
        # come from a counter that only grows, not scripts.size(), so a client
        # that loads and unloads throwaway scripts (kdotool, OpenDeck) can't
        # stop or rerun Loft's loft-bridge / loft-keys through a reused id.
        # Always on: no key (docs/KWIN.md §4.18).
        loft-kwin-patched = pkgs.kdePackages.kwin.overrideAttrs (old: {
          pname = "loft-kwin-patched";
          patches = (old.patches or [ ]) ++ [
            ./kwin/tile-while-moving-modifier.patch
            ./kwin/client-window-menu-service.patch
            ./kwin/unique-script-ids.patch
          ];
        });

        # Every package Loft patches, unpacked and patched but not built: says in
        # a minute whether the patches still apply (docs/PATCHES.md). Against
        # another nixpkgs: `nix build .#loft-patches --override-input nixpkgs …`.
        loft-patches =
          let
            patched =
              p:
              p.overrideAttrs (_: {
                name = "${p.name}-patched-source";
                outputs = [ "out" ];
                separateDebugInfo = false;
                phases = [
                  "unpackPhase"
                  "patchPhase"
                  "installPhase"
                ];
                nativeBuildInputs = [ ];
                buildInputs = [ ];
                propagatedBuildInputs = [ ];
                prePatch = "";
                postPatch = "";
                installPhase = "echo ${p.name} > $out";
              });
          in
          pkgs.runCommand "loft-patches" { } ''
            cat ${
              toString (
                map patched [
                  self'.packages.loft-kwin-patched
                  self'.packages.qtmultimedia-loft
                  self'.packages.nvidia-vaapi-driver-loft
                  self'.packages.loft-walker
                ]
              )
            } | tee $out
          '';

        # Sets [Windows] TileWhileMovingModifier while Loft runs (Option-drag
        # tiles, like macOS) and restores the previous value after
        # (nix/kwin-tile-modifier.sh; docs/KWIN.md §4.6).
        loft-kwin-tile-modifier = pkgs.writeShellApplication {
          name = "loft-kwin-tile-modifier";
          runtimeInputs = [
            pkgs.coreutils
            pkgs.dbus
            pkgs.gnused
            pkgs.kdePackages.kconfig
          ];
          text = builtins.readFile ./kwin-tile-modifier.sh;
        };

        # Points [Windows] ClientWindowMenuService at Loft's bridge while Loft
        # runs, so apps' own window menus are Loft's, and restores the previous
        # value after (nix/kwin-window-menu.sh; docs/KWIN.md §4.4).
        loft-kwin-window-menu = pkgs.writeShellApplication {
          name = "loft-kwin-window-menu";
          runtimeInputs = [
            pkgs.coreutils
            pkgs.dbus
            pkgs.gnused
            pkgs.kdePackages.kconfig
          ];
          text = builtins.readFile ./kwin-window-menu.sh;
        };

        # Selects Loft's decoration and macOS's button order in kwinrc while Loft
        # runs, and puts the previous ones back (nix/kwin-decoration.sh; docs/KWIN.md §5).
        loft-kwin-decoration = pkgs.writeShellApplication {
          name = "loft-kwin-decoration";
          runtimeInputs = [
            pkgs.coreutils
            pkgs.dbus
            pkgs.gawk
            pkgs.glib.bin # gdbus
            pkgs.gnused
            pkgs.kdePackages.kconfig
          ];
          text = builtins.readFile ./kwin-decoration.sh;
        };

        # The one-time move from studio-linux's paths (nix/migrate.sh), run by
        # the sessions and the home-manager activation.
        loft-migrate = pkgs.writeShellApplication {
          name = "loft-migrate";
          runtimeInputs = [
            pkgs.coreutils
            pkgs.gnugrep
            pkgs.gnused
          ];
          text = builtins.readFile ./migrate.sh;
        };

        default = self'.packages.loft-shell;
      };
    };
}
