# NixOS module: programs.loft.greeter — the login screen follows the lock screen.
# (Also brings programs.loft.fanControl, nix/modules/fans.nix.)
#
#   imports = [ inputs.loft.nixosModules.default ];
#   programs.loft.greeter.enable = true;
#
# Installs the `loft` SDDM theme (lock/sddm, nix/lock.nix) and makes it the
# greeter, with what pack designs need (QML_XHR_ALLOW_FILE_READ for reading
# the pack, qt5compat/qtmultimedia/qtsvg for qylock designs). The greeter
# reads /var/lib/loft/greeter, which `loft greeter sync` fills through
# `loft-greeter-install` (cli/loft/greeter_helper.py) run by pkexec; a polkit
# rule lets active local users of `group` do that without a password.
# /etc/loft/greeter.json tells the CLI the helper's path and whether a
# `loft theme apply` re-syncs the greeter (followLock). PLAN §4.5.
#
# With home-manager on the host, it also makes every user's
# programs.loft.niriPackage default to the system's programs.niri.package.
#
# Checks: niri-follows-system (that default), greeter-module (the options land in sddm.conf / polkit / etc) and
# greeter-vm (a NixOS VM: a wheel user logged in on tty1 runs `loft greeter
# sync` → pkexec → helper without a password; a user outside the group is
# refused; a theme change re-syncs in the background).
{ self, ... }:
{
  perSystem =
    { pkgs, lib, ... }:
    let
      machine = {
        imports = [ self.nixosModules.default ];
        programs.loft.greeter.enable = true;
        # What a desktop module (the fleet's MacTahoe) does; ours must win.
        services.displayManager.sddm.theme = lib.mkOverride 900 "MacTahoe-Dark";
      };
    in
    {
      checks.greeter-module =
        let
          sys = self.inputs.nixpkgs.lib.nixosSystem {
            modules = [
              machine
              {
                nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system;
                services.displayManager.sddm.enable = true;
                boot.loader.grub.enable = false;
                fileSystems."/" = {
                  device = "nodev";
                  fsType = "tmpfs";
                };
                system.stateVersion = "25.11";
              }
            ];
          };
          c = sys.config;
          sddmConf = c.environment.etc."sddm.conf.d/00-nixos.conf".source;
        in
        assert c.services.displayManager.sddm.theme == "loft";
        pkgs.runCommand "greeter-module" { } ''
          grep -qx 'Current=loft' ${sddmConf}
          grep -qx 'GreeterEnvironment=QML_XHR_ALLOW_FILE_READ=1' ${sddmConf}
          grep -q '"helper":"${
            lib.getExe self.packages.${pkgs.stdenv.hostPlatform.system}.loft-greeter-install
          }"' \
            ${c.environment.etc."loft/greeter.json".source}
          grep -q 'isInGroup("wheel")' ${pkgs.writeText "polkit.js" c.security.polkit.extraConfig}
          touch $out
        '';

      # Home-manager users' programs.loft.niriPackage defaults to the system's
      # niri (home-manager.sharedModules; stubbed here, Loft has no
      # home-manager input), and only when niri is the system's compositor.
      checks.niri-follows-system =
        let
          eval =
            extra:
            (self.inputs.nixpkgs.lib.nixosSystem {
              modules = [
                self.nixosModules.default
                {
                  options.home-manager.sharedModules = lib.mkOption {
                    type = lib.types.listOf lib.types.raw;
                    default = [ ];
                  };
                  config = {
                    nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system;
                    boot.loader.grub.enable = false;
                    fileSystems."/" = {
                      device = "nodev";
                      fsType = "tmpfs";
                    };
                    system.stateVersion = "25.11";
                  };
                }
                extra
              ];
            }).config;
          niriLoft = self.packages.${pkgs.stdenv.hostPlatform.system}.niri-loft;
          on = eval {
            programs.niri.enable = true;
            programs.niri.package = niriLoft;
          };
          off = eval { };
          shared = on.home-manager.sharedModules;
        in
        assert lib.length shared == 1;
        assert (lib.head shared).programs.loft.niriPackage.content == niriLoft;
        assert off.home-manager.sharedModules == [ ];
        pkgs.runCommand "niri-follows-system" { } "touch $out";

      # programs.loft.plasma: SDDM offers a "Loft" session that can be the
      # default (NixOS checks defaultSession against the provided sessions),
      # it runs Plasma's startup through the marker script, home-manager
      # users get programs.loft.plasma.enable, and Loft's KWin decoration is
      # installed system-wide.
      checks.plasma-session-module =
        let
          eval =
            extra:
            (self.inputs.nixpkgs.lib.nixosSystem {
              modules = [
                self.nixosModules.default
                {
                  options.home-manager.sharedModules = lib.mkOption {
                    type = lib.types.listOf lib.types.raw;
                    default = [ ];
                  };
                  config = {
                    nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system;
                    boot.loader.grub.enable = false;
                    fileSystems."/" = {
                      device = "nodev";
                      fsType = "tmpfs";
                    };
                    system.stateVersion = "25.11";
                    services.displayManager.sddm.enable = true;
                    services.desktopManager.plasma6.enable = true;
                    programs.loft.plasma.enable = true;
                    services.displayManager.defaultSession = "loft";
                  };
                }
                extra
              ];
            }).config;
          c = eval { };
          # kwinPackage: a stand-in package, so the check builds no KWin.
          kwin = pkgs.hello;
          ck = eval { programs.loft.plasma.kwinPackage = kwin; };
          sessions = c.services.displayManager.sessionData.desktops;
          shared = c.home-manager.sharedModules;
          hasKwin = lib.any (m: (m.programs.loft.plasma.kwinPackage.content or null) == kwin);
        in
        assert lib.any (m: (m.programs.loft.plasma.enable.content or null) == true) shared;
        # kwinPackage: off by default; set, it reaches home-manager and gets
        # the capability wrapper NixOS gives the stock kwin_wayland.
        assert !(c.security.wrappers ? loft-kwin_wayland) && !(hasKwin shared);
        assert hasKwin ck.home-manager.sharedModules;
        assert ck.security.wrappers.loft-kwin_wayland.source == "${kwin}/bin/kwin_wayland";
        assert ck.security.wrappers.loft-kwin_wayland.capabilities == "cap_sys_nice+ep";
        # KWin finds Loft's decoration in the system profile.
        assert lib.elem self.packages.${pkgs.stdenv.hostPlatform.system}.loft-kdecoration c.environment.systemPackages;
        pkgs.runCommand "plasma-session-module" { } ''
          f=${sessions}/share/wayland-sessions/loft.desktop
          grep -qx 'Name=Loft' "$f"
          grep -qx 'DesktopNames=KDE' "$f"
          exec=$(sed -n 's/^Exec=//p' "$f")
          grep -q 'plasma-session"$' "$exec"
          grep -q 'startplasma-wayland$' "$exec"
          # The plain Plasma entry is still there.
          ls ${sessions}/share/wayland-sessions/ | grep -q '^plasma'
          # The lock screen's shell package is in the system profile.
          grep -q '"Id": "dev.loft.desktop"' ${c.system.path}/share/plasma/shells/dev.loft.desktop/metadata.json
          test -f ${c.system.path}/share/plasma/shells/dev.loft.desktop/contents/lockscreen/LockScreen.qml
          grep -q 'DefaultSession=loft.desktop' ${c.environment.etc."sddm.conf.d/00-nixos.conf".source} \
            || grep -q 'Session=loft' ${c.environment.etc."sddm.conf.d/00-nixos.conf".source}
          touch $out
        '';

      checks.greeter-vm = pkgs.testers.runNixOSTest {
        name = "loft-greeter";
        # Takes about 35 s; the driver's default is an hour, as long as the CI job.
        globalTimeout = 300;
        nodes.machine = {
          imports = [ machine ];
          environment.systemPackages = [ self.packages.${pkgs.stdenv.hostPlatform.system}.loft ];
          users.users.alice = {
            isNormalUser = true;
            extraGroups = [ "wheel" ];
            password = "alice";
          };
          users.users.bob = {
            isNormalUser = true;
            password = "bob";
          };
          environment.variables = {
            LOFT_THEME_INDEX = "none";
            LOFT_LIBRARY = "none";
            LOFT_HOOKS = "greeter";
          };
        };
        testScript = ''
          import json
          machine.wait_for_unit("multi-user.target")
          machine.wait_until_tty_matches("1", "login: ")
          machine.send_chars("alice\n")
          machine.wait_until_tty_matches("1", "Password: ")
          machine.send_chars("alice\n")
          machine.wait_until_succeeds("pgrep -u alice bash")

          def as_alice(cmd, done):
              machine.send_chars(f"{cmd} > /tmp/{done}.log 2>&1; echo $? > /tmp/{done}.rc\n")
              machine.wait_for_file(f"/tmp/{done}.rc")
              print(machine.succeed(f"cat /tmp/{done}.log"))
              return machine.succeed(f"cat /tmp/{done}.rc").strip()

          assert as_alice("loft theme apply loft", "apply") == "0"
          # The first apply already follows, in the background; it logs the outcome.
          synclog = "/home/alice/.local/state/loft/greeter-sync.log"
          machine.wait_until_succeeds(f"grep -q 'loft-greeter-install\\|failed' {synclog}", timeout=120)
          print(machine.succeed(f"cat {synclog}"))
          machine.succeed("test -f /var/lib/loft/greeter/greeter.json")
          assert as_alice("loft greeter sync", "sync") == "0"
          meta = json.loads(machine.succeed("cat /var/lib/loft/greeter/greeter.json"))
          assert meta["user"] == "alice", meta
          machine.succeed("test -L /var/lib/loft/greeter")
          machine.succeed("stat -c '%U %a' /var/lib/loft/greeter/theme.json | grep -qx 'root 644'")

          # A theme change re-syncs in the background (followLock).
          key = meta["key"]
          assert as_alice("loft material set glass.opacity 0.3", "set") == "0"
          machine.wait_until_succeeds(
              f"! grep -q '\"key\": \"{key}\"' /var/lib/loft/greeter/greeter.json", timeout=60
          )

          # Not in the group (and not an active local session): refused.
          helper = json.loads(machine.succeed("cat /etc/loft/greeter.json"))["helper"]
          machine.fail(f"su - bob -c '/run/wrappers/bin/pkexec --disable-internal-agent {helper} reset'")
          machine.succeed("test -L /var/lib/loft/greeter")

          # Reset: back to the built-in design.
          assert as_alice("loft greeter reset", "reset") == "0"
          machine.fail("test -e /var/lib/loft/greeter")
        '';
      };
    };

  flake.nixosModules.default =
    {
      config,
      lib,
      options,
      pkgs,
      ...
    }:
    let
      cfg = config.programs.loft.greeter;
      plasmaCfg = config.programs.loft.plasma;
      plasmaWorkspace = config.programs.loft.plasma.workspacePackage;

      # The "Loft" login entry: Plasma's own startup (KWin + the KDE
      # services, the same command as NixOS's "Plasma" entry), recorded so
      # the user units know this session is Loft's (loft-plasma in
      # nix/modules/home.nix). exec keeps the PID: the marker names the
      # startplasma-wayland process for as long as the session runs.
      loftPlasmaStart = pkgs.writeShellScript "loft-plasma-session" ''
        rt="''${XDG_RUNTIME_DIR:-/run/user/$(${pkgs.coreutils}/bin/id -u)}/loft"
        ${pkgs.coreutils}/bin/mkdir -p "$rt"
        echo "$$" > "$rt/plasma-session"
        ${pkgs.coreutils}/bin/rm -f "$rt/plasma-session.plasma"
        exec ${plasmaWorkspace}/libexec/plasma-dbus-run-session-if-needed ${plasmaWorkspace}/bin/startplasma-wayland
      '';
      loftPlasmaSession =
        pkgs.runCommand "loft-plasma-session"
          {
            passthru.providedSessions = [ "loft" ];
            desktop = ''
              [Desktop Entry]
              Type=Application
              Name=Loft
              Comment=KDE Plasma with the Loft shell
              Exec=${loftPlasmaStart}
              TryExec=${plasmaWorkspace}/bin/startplasma-wayland
              DesktopNames=KDE
            '';
            passAsFile = [ "desktop" ];
          }
          ''
            mkdir -p $out/share/wayland-sessions
            cp $desktopPath $out/share/wayland-sessions/loft.desktop
          '';
      sddm = config.services.displayManager.sddm;
      sp = self.packages.${pkgs.stdenv.hostPlatform.system};
      helper = lib.getExe sp.loft-greeter-install;
    in
    {
      # programs.loft.fanControl (nix/modules/fans.nix).
      imports = [ self.nixosModules.fanControl ];

      options.programs.loft.plasma = {
        enable = lib.mkEnableOption ''
          a "Loft" login session: KDE Plasma (KWin and the KDE services) with
          Loft's shell in place of plasmashell, next to the plain "Plasma"
          one. Every home-manager user gets `programs.loft.plasma.enable` by
          default. Make it the default with
          `services.displayManager.defaultSession = "loft"`'';

        workspacePackage = lib.mkOption {
          type = lib.types.package;
          default = pkgs.kdePackages.plasma-workspace;
          defaultText = lib.literalExpression "pkgs.kdePackages.plasma-workspace";
          description = "The plasma-workspace whose startplasma-wayland the session runs (the system's Plasma).";
        };

        kwinPackage = lib.mkOption {
          type = lib.types.nullOr lib.types.package;
          default = null;
          example = lib.literalExpression "inputs.loft.packages.\${pkgs.stdenv.hostPlatform.system}.loft-kwin-patched";
          description = ''
            A KWin for Plasma sessions instead of the system's, e.g. Loft's
            `loft-kwin-patched` (Option-drag tiles while Loft runs; see the
            home-manager option `programs.loft.plasma.tileModifier`). Gives
            it the CAP_SYS_NICE that NixOS gives the system's KWin
            (/run/wrappers/bin/loft-kwin_wayland: realtime scheduling for
            the compositor), and makes it every home-manager user's
            `programs.loft.plasma.kwinPackage`, which starts it. Only KWin
            is rebuilt; the rest of Plasma stays the system's.
          '';
        };
      };

      options.programs.loft.greeter = {
        enable = lib.mkEnableOption "the Loft login screen (SDDM theme `loft`), showing the lock design you sync to it";

        group = lib.mkOption {
          type = lib.types.str;
          default = "wheel";
          description = "Members of this group (active, local sessions) may install the login screen's design without a password.";
        };

        followLock = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = ''
            Whether `loft theme apply` (and lock facet changes) re-sync the login
            screen in the background by default. Each user can override it with
            `loft greeter follow on|off`.
          '';
        };

        maxSize = lib.mkOption {
          type = lib.types.ints.positive;
          default = 512;
          description = "Largest greeter pack the helper accepts, in MiB (video backgrounds count).";
        };
      };

      config = lib.mkMerge [
        # Every home-manager user's programs.loft.niriPackage follows the
        # system's niri: on a host running niri-loft, users who don't set it
        # still get its per-workspace wallpapers and title bars, and nobody's
        # Loft fragment includes KDL the running niri would reject (or leaves
        # out what it supports). A user's own setting still wins.
        (lib.optionalAttrs (options ? home-manager.sharedModules) {
          home-manager.sharedModules = lib.mkIf config.programs.niri.enable [
            { programs.loft.niriPackage = lib.mkDefault config.programs.niri.package; }
          ];
        })
        (lib.mkIf plasmaCfg.enable (
          lib.mkMerge [
            {
              assertions = [
                {
                  assertion = config.services.desktopManager.plasma6.enable;
                  message = "programs.loft.plasma needs KDE Plasma 6 (services.desktopManager.plasma6.enable).";
                }
              ];
              services.displayManager.sessionPackages = [ loftPlasmaSession ];
              # Loft's KWin decoration (dev.loft.decoration): in the system
              # profile, so KWin finds it on QT_PLUGIN_PATH. loft-plasma-shell
              # selects it only while Loft runs (loft-kwin-decoration).
              environment.systemPackages = [
                sp.loft-kdecoration
                sp.loft-plasma-lockscreen
              ];
              # Plasma's lock screen with Loft's design: the shell package
              # dev.loft.desktop (docs/KWIN.md §4.3). Installed only; the
              # home-manager module points KWin at it in Loft sessions.
            }
            (lib.optionalAttrs (options ? home-manager.sharedModules) {
              home-manager.sharedModules = [ { programs.loft.plasma.enable = lib.mkDefault true; } ];
            })
            # The same capability NixOS's Plasma module gives kwin_wayland.
            (lib.mkIf (plasmaCfg.kwinPackage != null) {
              security.wrappers.loft-kwin_wayland = {
                owner = "root";
                group = "root";
                capabilities = "cap_sys_nice+ep";
                source = "${lib.getBin plasmaCfg.kwinPackage}/bin/kwin_wayland";
              };
            })
            (lib.optionalAttrs (options ? home-manager.sharedModules) {
              home-manager.sharedModules = lib.mkIf (plasmaCfg.kwinPackage != null) [
                { programs.loft.plasma.kwinPackage = lib.mkDefault plasmaCfg.kwinPackage; }
              ];
            })
          ]
        ))
        (lib.mkIf cfg.enable {
          services.displayManager.sddm = {
            # Above mkDefault and the mkOverride 900 a desktop module may use
            # for its own theme, below a plain definition in the host config.
            theme = lib.mkOverride 800 "loft";
            extraPackages = [
              pkgs.kdePackages.qt5compat
              pkgs.kdePackages.qtmultimedia
              pkgs.kdePackages.qtsvg
            ];
            # sddm.nix sets this for its kwin greeter compositor; settings
            # replace it, so keep that value alongside ours.
            settings.General.GreeterEnvironment = lib.concatStringsSep "," (
              lib.optional (
                sddm.wayland.enable && sddm.wayland.compositor == "kwin"
              ) "QT_WAYLAND_SHELL_INTEGRATION=layer-shell"
              ++ [ "QML_XHR_ALLOW_FILE_READ=1" ]
            );
          };

          environment.systemPackages = [
            sp.loft-sddm-theme
            sp.loft-greeter-install
          ];

          environment.etc."loft/greeter.json".text = builtins.toJSON {
            inherit helper;
            inherit (cfg) followLock group;
            maxBytes = cfg.maxSize * 1024 * 1024;
          };

          systemd.tmpfiles.rules = [
            "d /var/lib/loft 0755 root root -"
            "d /var/lib/loft/themes 0755 root root -"
          ];

          security.polkit.enable = true;
          # `loft greeter sync` runs the helper through pkexec, whose setuid
          # wrapper NixOS no longer installs by default.
          security.polkit.enablePkexecWrapper = lib.mkDefault true;
          security.polkit.extraConfig = ''
            // Loft: `loft greeter sync` installs the login screen's design.
            polkit.addRule(function (action, subject) {
              if (action.id == "org.freedesktop.policykit.exec" &&
                  action.lookup("program") == "${helper}" &&
                  subject.local && subject.active &&
                  subject.isInGroup("${cfg.group}")) {
                return polkit.Result.YES;
              }
            });
          '';
        })
      ];
    };
}
