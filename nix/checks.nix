# `nix flake check`: theme engine tests.
#
#   theme-schema    built-in packs (and the test fixture) match themes/schema.json
#   theme-unit      tests/test_*.py: renderer + manager against scratch dirs (greeter
#                   sync + its privileged helper: tests/test_greeter.py), the
#                   cozytile:/qylock: importers against local fake upstream repos, and
#                   vibes (pack collections, ranking, index links), and the Utilities
#                   helpers (ports, flake updates, cleaner, media tools), the capture
#                   helpers (scrolling-capture stitcher down and sideways — sticky panels,
#                   no-overlap fallback, direction detection —, Auto Scroll's stop logic with
#                   a fake loft-pointer, recording zooms), Apps to leave alone
#                   → xremap (tests/test_keys.py), spaces/templates and the instance fixtures
#                   against schemas/space-1.json, shell-binds → the Plasma session's KWin
#                   shortcut script and the record/revert of taken keys (tests/test_kwinkeys.py),
#                   and Spotify themed by Loft
#                   (tests/test_spotify.py: palette → text scheme, wrapper rewriting on a fake
#                   Spotify tree, version-change detection, setup with a fake spicetify, the
#                   `spotify` hook) — all offline
#   theme-golden    rendering the built-ins reproduces tests/golden/ byte for byte, and so
#                   does `loft theme render loft@dark|loft@light` (the facet model's gate;
#                   tests/test_resolve.py also checks imported packs through the v1 adapter
#                   against the frozen v1 renderer, tests/v1_reference.py, and
#                   tests/test_render_units.py the per-unit cache keys and hook diffing)
#   kvantum-corners  the golden Kvantum themes drawn by Qt and Kvantum offscreen
#                   (tests/qt_corners.py) at scale 1, 1.25, 1.5 and 2: every SVG part's
#                   box is its frame size, and no gaps beside the corners of buttons (all
#                   states), combo boxes, fields, group boxes and menus
#   ghostty-config  each rendered ghostty.conf passes `ghostty +validate-config`
#   loft-config     the crate builds and its tests pass (shortcuts, window rules, an older
#                   install's niri.json carried over; spaces: roles over the wallsets
#                   fixtures, templates + instances)
#   loft-config-clippy  `cargo clippy --all-targets -D warnings`
#   loft-appmenu    the global menu daemon builds and its tests pass
#   loft-appmenu-clippy  the same clippy gate for it
#   loft-kwin       the KWin backend daemon builds and its tests pass (KWin snapshots →
#                   windows/workspaces: stable ids, one workspace per
#                   desktop × output, focus and timestamps)
#   loft-kwin-clippy  the same clippy gate for it
#   loft-sleep      the sleep watcher builds and its tests pass (fake BlueZ adapters +
#                   sleep lock: off before sleep, back on after, only what was on)
#   loft-sleep-clippy  the same clippy gate for it
#   loft-kdecoration  Loft's KWin decoration plugin builds against KDecoration3 and its
#                   ctest passes (kdecoration.ini parsing: appearance, Tahoe defaults,
#                   #rrggbbaa overrides, clamps)
#   qml-syntax      every QML/JS file under src/ and lock/ parses (qmllint; unresolved
#                   types and imports are ignored), and a broken file is caught
#   kwin-bridge     the KWin script (crates/loft-kwin/src/bridge.js) against a fake
#                   workspace: snapshots, name lookup, window rules, expected windows
#   spicetify-live  Spotify's live recolor extension (spicetify/loft-live.js): colors.css
#                   re-read cache-busted and swapped in at the same cascade slot
#   loft-input      the test driver builds and its tests pass (keymaps, combos,
#                   script parsing, screenshot geometry), and loft-pointer's
#                   Auto Scroll pacing / stop / restore logic (motion + wheel only, vertical
#                   or horizontal)
#   loft-input-clippy  the same clippy gate for it
#   glass           the contrast arithmetic of the neutral glass (src/components/glass.js)
#   shaders         each compiled shader in src/ (*.qsb) is what its source compiles to
#   clipboard-urlclean  Clean URL's tracking-parameter stripping (src/services/urlclean.js),
#                   and that dropping the original link leaves other clips alone (cliphist)
#   phone-protocol  the iPhone bridge's tetherd protocol (src/services/phone.js): a recorded
#                   subscribed session (tests/fixtures/tether/session.jsonl) replayed through
#                   the reducer — threads, dedup, fresh-message detection, calls, battery;
#                   tests/test_phone_fake.py (theme-unit) checks the fake tetherd the
#                   headless sessions use against the same fixture
#   wallpaper-sets  display roles + set resolution (src/services/wallsets.js), against the
#                   fixture tests/test_wallsets.py checks cli/loft/wallsets.py with
#   appmenu-focus   what loft-appmenu is told about the focused window (src/services/appmenu.js)
#   lint-compositor  nothing asks which compositor runs (tests/lint_compositor.sh)
#   quit            which windows quitting an app closes (src/services/quit.js)
#   display-changes  what Settings → Displays applies and puts back (src/settings/displaychanges.js)
#   recorder        two recordings right after each other are each announced under their own
#                   name, a failed one says why (src/services/Recorder.qml in Quickshell,
#                   fake recorders)
#   keepawake       which logind locks Keep Awake takes (src/services/keepawake.js)
#   names           names in lists: apps without one show and sort by their app ID
#                   (src/services/names.js), and no name sort in src/ goes around it
#   file-urls       names with "#", "?" or "%" stay whole in file:// links
#                   (src/services/fileurl.js), and nothing in src/ uses encodeURI for one
#   capture-modes   the capture selector's saved mode, and that captures and exported clips
#                   never replace each other (src/capture/capturemodes.js)
#   brightness      a display ends on the last brightness set, also with a slow ddcutil and while
#                   the displays are being read (the real service, a slow fake)
#   island-paging   the Dynamic Island's wheel / swipe paging (src/island/paging.js: one
#                   page per notch or swipe) and that its WheelHandlers take every device
#                   and both axes
#   app-icons       app icon candidates (src/services/appicons.js): names deduplicated,
#                   each themed lookup once (misses too), order-independent entry signature
#   quick-changes   a second change while the command for the first runs isn't lost: Media Tools'
#                   files, the key repeat, the Cleaner's schedule (real services, slow fakes)
#   icon-threads    TemplateIcon (tray icons) loads theme icons on the GUI thread only, and
#                   still tells badges from symbolic icons: the real component, offscreen,
#                   with an image provider that records each request's thread
#   launcher-bangs  Spotlight's bangs provider in a real elephant; building loft-elephant for it
#                   also runs the calculator + commands providers' Go tests (units, time
#                   zones, scoring, script metadata/arguments)
#
# After an intended output change, refresh the goldens from a checkout:
#   for t in tokyonight latte; do rm -rf tests/golden/$t; LOFT_THEME_INDEX=none nix run .#loft -- theme render themes/$t tests/golden/$t; done
{ lib, ... }:
{
  perSystem =
    { pkgs, self', ... }:
    let
      loft = lib.getExe self'.packages.loft;
      builtin = self'.packages.loft-themes-builtin;
      fixture = ../tests/fixtures/glassless;
      python = pkgs.python3.withPackages (ps: [ ps.jsonschema ]);
      testSrc = lib.fileset.toSource {
        root = ../.;
        fileset = lib.fileset.unions [
          ../cli
          ../templates
          ../themes
          ../packs
          ../schemas
          ../spicetify
          ../tests
          ../schemas
          ../spaces
          # tests/test_parity.py, tests/test_kwinkeys.py: the default shortcuts.
          ../shortcuts
          # tests/test_kwinkeys.py: the launcher's modes.
          ../launcher/loft-launcher.sh
          # tests/test_live_guard.py: the test tools and their guard.
          ../nix/dev
          # tests/test_glass.py: the shell's glass curve against the renderer's;
          # tests/test_mcp.py: its IPC handlers.
          ../src
          # tests/test_mcp.py: the window rule fields.
          ../crates/loft-config/src/window_rules.rs
        ];
      };
      check =
        name: nativeBuildInputs: script:
        pkgs.runCommand name { inherit nativeBuildInputs; } script;
    in
    {
      checks = {
        theme-schema = check "theme-schema" [ ] ''
          ${loft} theme validate ${../themes}/tokyonight ${../themes}/latte ${fixture}
          touch $out
        '';

        theme-unit =
          check "theme-unit"
            [
              pkgs.git
              pkgs.ffmpeg # tests/test_systools.py: a real Make GIF run; test_capture.py: a zoomed export
            ]
            ''
              export HOME=$TMPDIR LOFT_THEME_INDEX=none
              cd ${testSrc}
              PYTHONPATH=cli PYTHONDONTWRITEBYTECODE=1 ${python}/bin/python3 -m unittest discover -s tests -v
              touch $out
            '';

        theme-golden = check "theme-golden" [ pkgs.diffutils ] ''
          for t in tokyonight latte; do
            diff -ru ${../tests/golden}/$t ${builtin}/$t
          done
          # The facet model's regression gate: the built-in `loft` theme (and
          # the old names, now aliases) renders exactly what the v1 packs did.
          export HOME=$TMPDIR LOFT_THEME_INDEX=none LOFT_LIBRARY=none LOFT_STATE_DIR=$TMPDIR/state
          for pair in loft@dark:tokyonight loft@light:latte tokyonight:tokyonight latte:latte; do
            ${loft} theme render "''${pair%%:*}" "out-''${pair%%:*}"
            diff -ru ${../tests/golden}/''${pair##*:} "out-''${pair%%:*}"
          done
          touch $out
        '';

        kvantum-corners =
          check "kvantum-corners" [ (pkgs.python3.withPackages (ps: [ ps.pyside6 ])) ]
            ''
              export HOME=$TMPDIR XDG_RUNTIME_DIR=$TMPDIR QT_QPA_PLATFORM=offscreen QT_STYLE_OVERRIDE=kvantum
              export FONTCONFIG_FILE=${pkgs.makeFontsConf { fontDirectories = [ pkgs.dejavu_fonts ]; }}
              export QT_PLUGIN_PATH=${pkgs.kdePackages.qtbase}/lib/qt-6/plugins:${pkgs.kdePackages.qtstyleplugin-kvantum}/lib/qt-6/plugins
              for t in tokyonight latte; do
                for scale in 1 1.25 1.5 2; do
                  QT_SCALE_FACTOR=$scale python3 ${../tests/qt_corners.py} ${../tests/golden}/$t
                done
              done
              touch $out
            '';

        clipboard-urlclean = check "clipboard-urlclean" [ pkgs.nodejs-slim pkgs.gawk ] ''
          node ${../tests/urlclean.test.js} ${../src/services/urlclean.js} ${lib.getExe pkgs.cliphist}
          touch $out
        '';

        lint-compositor = check "lint-compositor" [ ] ''
          bash ${../tests/lint_compositor.sh} ${../src}
          touch $out
        '';

        keepawake = check "keepawake" [ pkgs.nodejs-slim ] ''
          node ${../tests/keepawake.test.js} ${../src/services/keepawake.js}
          touch $out
        '';

        file-urls = check "file-urls" [ pkgs.nodejs-slim ] ''
          node ${../tests/fileurl.test.js} ${../src/services/fileurl.js} ${../src}
          touch $out
        '';

        names = check "names" [ pkgs.nodejs-slim ] ''
          node ${../tests/names.test.js} ${../src/services/names.js} ${../src}
          touch $out
        '';

        appmenu-focus = check "appmenu-focus" [ pkgs.nodejs-slim ] ''
          node ${../tests/appmenu.test.js} ${../src/services/appmenu.js}
          touch $out
        '';

        display-changes = check "display-changes" [ pkgs.nodejs-slim ] ''
          node ${../tests/displaychanges.test.js} ${../src/settings/displaychanges.js}
          touch $out
        '';

        recorder = check "recorder" [ pkgs.quickshell ] ''
          bash ${../tests/recorder}/run.sh ${../src/services/Recorder.qml}
          touch $out
        '';

        quit = check "quit" [ pkgs.nodejs-slim ] ''
          node ${../tests/quit.test.js} ${../src/services/quit.js}
          touch $out
        '';

        qml-syntax = check "qml-syntax" [ pkgs.python3 ] ''
          lint="python3 ${../tests/qml_syntax.py} --qmllint ${lib.getExe' pkgs.kdePackages.qtdeclarative "qmllint"}"
          $lint ${../src} ${../lock}
          printf 'import QtQuick\nItem { width: (1 + ; }\n' > Broken.qml
          if $lint Broken.qml; then
            echo "qml-syntax: a broken file passed" >&2
            exit 1
          fi
          touch $out
        '';

        kwin-bridge = check "kwin-bridge" [ pkgs.nodejs-slim ] ''
          node ${../tests/kwin-bridge.test.js} ${../crates/loft-kwin/src/bridge.js}
          touch $out
        '';

        spicetify-live = check "spicetify-live" [ pkgs.nodejs-slim ] ''
          node ${../tests/spicetify-live.test.js} ${../spicetify/loft-live.js}
          touch $out
        '';

        phone-protocol = check "phone-protocol" [ pkgs.nodejs-slim ] ''
          node ${../tests/phone.test.js} ${../src/services/phone.js} ${../tests/fixtures/tether/session.jsonl}
          touch $out
        '';

        wallpaper-sets = check "wallpaper-sets" [ pkgs.nodejs-slim ] ''
          node ${../tests/wallsets.test.js} ${../src/services/wallsets.js} ${../tests/fixtures/wallsets/layouts.json}
          touch $out
        '';

        app-icons = check "app-icons" [ pkgs.nodejs-slim ] ''
          node ${../tests/appicons.test.js} ${../src/services/appicons.js}
          touch $out
        '';

        icon-threads =
          check "icon-threads"
            [
              pkgs.stdenv.cc
              pkgs.pkg-config
              pkgs.qt6.qtbase
              pkgs.qt6.qtdeclarative
            ]
            ''
              g++ -std=c++20 -O1 -fPIC ${../tests/icon-threads}/main.cpp -o icon-threads \
                $(pkg-config --cflags --libs Qt6Quick Qt6Test)
              export HOME=$TMPDIR XDG_RUNTIME_DIR=$TMPDIR QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software
              export QT_PLUGIN_PATH=${pkgs.qt6.qtbase}/${pkgs.qt6.qtbase.qtPluginPrefix}
              export QML_IMPORT_PATH=${../tests/icon-threads}:${pkgs.qt6.qtdeclarative}/${pkgs.qt6.qtbase.qtQmlPrefix}
              ./icon-threads ${../src/components/TemplateIcon.qml}
              touch $out
            '';

        workspace-icons = check "workspace-icons" [ pkgs.nodejs-slim ] ''
          node ${../tests/wsicons.test.js} ${../src/services/wsicons.js}
          touch $out
        '';

        menu-items = check "menu-items" [ pkgs.nodejs-slim ] ''
          node ${../tests/menuitems.test.js} ${../src/components/menuitems.js}
          touch $out
        '';

        glass = check "glass" [ pkgs.nodejs-slim ] ''
          node ${../tests/glass.test.js} ${../src/components/glass.js}
          touch $out
        '';

        # The shell also runs straight from a checkout, so the compiled shaders
        # are committed; each must be what its source compiles to.
        shaders = check "shaders" [ pkgs.kdePackages.qtshadertools ] ''
          cd ${../src}
          stale=0
          for frag in $(find . -name '*.frag'); do
            qsb --glsl "100 es,120,150" --hlsl 50 --msl 12 -o "$TMPDIR/built.qsb" "$frag" > /dev/null
            if ! cmp "$TMPDIR/built.qsb" "$frag.qsb"; then
              echo "src/$frag.qsb is stale: compile it as src/$frag says, with qtshadertools ${pkgs.kdePackages.qtshadertools.version}" >&2
              stale=1
            fi
          done
          for bin in $(find . -name '*.qsb'); do
            [ -f "''${bin%.qsb}" ] || { echo "src/$bin has no source" >&2; stale=1; }
          done
          [ "$stale" = 0 ]
          touch $out
        '';

        settings-nav = check "settings-nav" [ pkgs.nodejs-slim ] ''
          node ${../tests/lock-guard.test.js} ${../lock/plasma/contents/lockscreen/guard.js}
          node ${../tests/settingsnav.test.js} ${../src/settings/settingsnav.js} ${../src/settings/SettingsApp.qml} ${../src} ${../launcher}
          touch $out
        '';

        quick-changes = check "quick-changes" [ pkgs.quickshell ] ''
          bash ${../tests/quick-changes}/run.sh ${../src/services}
          touch $out
        '';

        capture-modes = check "capture-modes" [ pkgs.nodejs-slim ] ''
          node ${../tests/capturemodes.test.js} ${../src/capture/capturemodes.js}
          touch $out
        '';

        brightness = check "brightness" [ pkgs.quickshell ] ''
          bash ${../tests/brightness}/run.sh ${../src/services}
          touch $out
        '';

        switcher = check "switcher" [ pkgs.nodejs-slim ] ''
          node ${../tests/switcher.test.js} ${../src/switcher/switching.js}
          touch $out
        '';

        island-paging = check "island-paging" [ pkgs.nodejs-slim ] ''
          node ${../tests/island-paging.test.js} ${../src/island/paging.js} ${../src/island/Island.qml}
          touch $out
        '';

        loft-config = self'.packages.loft-config;

        loft-config-clippy = self'.packages.loft-config.overrideAttrs (old: {
          pname = "loft-config-clippy";
          nativeBuildInputs = old.nativeBuildInputs ++ [ pkgs.clippy ];
          dontCargoBuild = true;
          doCheck = false;
          buildPhase = ''
            cargo clippy --offline -p loft-config --all-targets -- -D warnings
          '';
          installPhase = "touch $out";
        });

        loft-appmenu = self'.packages.loft-appmenu;

        loft-appmenu-clippy = self'.packages.loft-appmenu.overrideAttrs (old: {
          pname = "loft-appmenu-clippy";
          nativeBuildInputs = old.nativeBuildInputs ++ [ pkgs.clippy ];
          dontCargoBuild = true;
          doCheck = false;
          buildPhase = ''
            cargo clippy --offline -p loft-appmenu --all-targets -- -D warnings
          '';
          installPhase = "touch $out";
        });

        loft-kwin = self'.packages.loft-kwin;

        loft-kwin-clippy = self'.packages.loft-kwin.overrideAttrs (old: {
          pname = "loft-kwin-clippy";
          nativeBuildInputs = old.nativeBuildInputs ++ [ pkgs.clippy ];
          dontCargoBuild = true;
          doCheck = false;
          buildPhase = ''
            cargo clippy --offline -p loft-kwin --all-targets -- -D warnings
          '';
          installPhase = "touch $out";
        });

        loft-sleep = self'.packages.loft-sleep;

        loft-kdecoration = self'.packages.loft-kdecoration;

        loft-sleep-clippy = self'.packages.loft-sleep.overrideAttrs (old: {
          pname = "loft-sleep-clippy";
          nativeBuildInputs = old.nativeBuildInputs ++ [ pkgs.clippy ];
          dontCargoBuild = true;
          doCheck = false;
          buildPhase = ''
            cargo clippy --offline -p loft-sleep --all-targets -- -D warnings
          '';
          installPhase = "touch $out";
        });

        loft-input = self'.packages.loft-input;

        loft-input-clippy = self'.packages.loft-input.overrideAttrs (old: {
          pname = "loft-input-clippy";
          nativeBuildInputs = old.nativeBuildInputs ++ [ pkgs.clippy ];
          dontCargoBuild = true;
          doCheck = false;
          buildPhase = ''
            cargo clippy --offline -p loft-input --all-targets -- -D warnings
          '';
          postInstall = "";
          installPhase = "touch $out";
        });

        # Spotlight's bangs provider against a real elephant (only that
        # provider loaded): ranking, scopes, quicklinks, URL filling.
        launcher-bangs = check "launcher-bangs" [ pkgs.python3 ] ''
          export HOME=$TMPDIR XDG_RUNTIME_DIR=$TMPDIR/run XDG_CONFIG_HOME=$TMPDIR/cfg XDG_CACHE_HOME=$TMPDIR/cache
          cfg=$XDG_CONFIG_HOME/elephant
          mkdir -p $XDG_RUNTIME_DIR $cfg
          el=${self'.packages.loft-elephant}
          ignored=$(cd $el/lib/elephant/providers && ls *.so | sed 's/\.so$//' | grep -vx bangs | sed 's/.*/"&"/' | paste -sd, -)
          echo "ignored_providers = [$ignored]" > $cfg/elephant.toml
          printf '#!/bin/sh\necho "$1" >> %s\n' $TMPDIR/opened > $TMPDIR/open
          chmod +x $TMPDIR/open
          {
            echo 'data = "${self'.packages.loft-bangs}/bangs.json"'
            echo "settings = \"$TMPDIR/spotlight.json\""
            echo 'defaults = "${../launcher/spotlight-defaults.json}"'
            echo "command = \"$TMPDIR/open\""
            echo 'favicons = false'
          } > $cfg/bangs.toml
          $el/bin/elephant > elephant.log 2>&1 &
          for _ in $(seq 1 100); do [ -S $XDG_RUNTIME_DIR/elephant/elephant.sock ] && break; sleep 0.1; done
          python3 ${../tests/bangs_provider.py} $el/bin/elephant $TMPDIR/opened || { cat elephant.log; exit 1; }
          kill %1
          touch $out
        '';

        ghostty-config = check "ghostty-config" [ pkgs.ghostty ] ''
          export HOME=$TMPDIR
          for t in ${builtin}/tokyonight ${builtin}/latte; do
            ghostty +validate-config --config-file="$t/ghostty.conf"
          done
          touch $out
        '';
      };
    };
}
