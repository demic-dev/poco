{
  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixpkgs-unstable";
  # The iPhone's side of Settings › Phone and the AirPods extras (boards HContinuity, HHeadphones).
  inputs.tether = {
    url = "github:zackb/tether";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    { self, nixpkgs, tether }:
    let
      forAll = f: nixpkgs.lib.genAttrs [ "aarch64-linux" "x86_64-linux" ] (system: f nixpkgs.legacyPackages.${system});
    in
    {
      packages = forAll (pkgs: {
        # What the `;` palette searches (board HEmoji): emoji, character names, CLDR's names in
        # every language, the Compose table and HTML's entity names.
        chars = pkgs.runCommand "poco-chars" { nativeBuildInputs = [ pkgs.python3 ]; } ''
          mkdir -p $out
          ln -s ${pkgs.unicode-emoji}/share/unicode/emoji/emoji-test.txt $out/
          ln -s ${pkgs.unicode-character-database}/share/unicode/UnicodeData.txt $out/
          ln -s ${pkgs.cldr-annotations}/share/unicode/cldr/common/annotations $out/
          ln -s ${pkgs.libx11}/share/X11/locale/en_US.UTF-8/Compose $out/
          python3 -c 'import html.entities as e; print("\n".join(f"{c}\t{n}" for c, n in e.codepoint2name.items()))' > $out/entities.tsv
        '';

        # WordNet 3.0's index, data and exception files for `?` (board HLauncherGlass). Copying
        # the twelve files keeps Tk, which the wordnet package's closure pulls in, out.
        wordnet = pkgs.runCommand "poco-wordnet" { } ''
          mkdir -p $out
          cp ${pkgs.wordnet}/dict/{index,data}.{noun,verb,adj,adv} ${pkgs.wordnet}/dict/{noun,verb,adj,adv}.exc $out/
        '';

        # Renders the pointer theme (board HCursor) from cursors/ in any colours.
        poco-cursors = pkgs.writeShellApplication {
          name = "poco-cursors";
          runtimeInputs = [ pkgs.librsvg pkgs.xcursorgen pkgs.gawk ];
          text = builtins.readFile ./scripts/cursors.sh;
        };

        # The pointer theme in calm's colours, for apps that start before pocod renders yours.
        cursors = pkgs.runCommand "poco-cursors-theme" { } ''
          ${self.packages.${pkgs.stdenv.hostPlatform.system}.poco-cursors}/bin/poco-cursors ${./cursors} $out/share/icons/poco '#1E1F23' '#F6F5F1' '#AEB9CF' 0.25
        '';

        pocod = pkgs.rustPlatform.buildRustPackage {
          pname = "pocod";
          version = (builtins.fromTOML (builtins.readFile ./daemon/Cargo.toml)).package.version;
          src = ./daemon;
          cargoLock.lockFile = ./daemon/Cargo.lock;
          env.POCO_WORDNET = self.packages.${pkgs.stdenv.hostPlatform.system}.wordnet;
          nativeBuildInputs = [ pkgs.makeWrapper ];
          # The portal backend's registration (board HPortals), activated as the user unit.
          preInstall = ''
            install -Dm444 ${./nix/portal/poco.portal} $out/share/xdg-desktop-portal/portals/poco.portal
            install -Dm444 ${./nix/portal/org.freedesktop.impl.portal.desktop.poco.service} $out/share/dbus-1/services/org.freedesktop.impl.portal.desktop.poco.service
          '';
          # The calculator, clipboard history, night light, volume, shell sounds, themes, typing
          # characters, screenshots, recording and the dictionaries (curl, tar, xz, gzip, unzip and
          # sha512sum unpack and check them).
          postInstall = ''
            wrapProgram $out/bin/pocod --prefix PATH : ${pkgs.lib.makeBinPath [ pkgs.libqalculate pkgs.wl-clipboard pkgs.wlsunset pkgs.wireplumber pkgs.pipewire pkgs.dconf pkgs.procps pkgs.git pkgs.xdg-terminal-exec pkgs.wtype pkgs.bubblewrap pkgs.curl pkgs.cups pkgs.xdg-utils pkgs.grim pkgs.wf-recorder pkgs.ffmpeg pkgs.satty pkgs.pulseaudio pkgs.gnutar pkgs.xz pkgs.gzip pkgs.unzip pkgs.coreutils self.packages.${pkgs.stdenv.hostPlatform.system}.poco-cursors ]} \
              --set-default POCO_CURSORS ${./cursors} \
              --set-default POCO_SOUNDS ${pkgs.sound-theme-freedesktop}/share/sounds/freedesktop/stereo \
              --set-default POCO_CHARS ${self.packages.${pkgs.stdenv.hostPlatform.system}.chars} \
              --set-default POCO_WORDNET ${self.packages.${pkgs.stdenv.hostPlatform.system}.wordnet} \
              --set-default POCO_XKB ${pkgs.xkeyboard_config}/share/X11/xkb/rules/base.lst
          '';
          meta.mainProgram = "pocod";
        };

        # Tether without tether-dialog: tetherd then leaves pairing to the clients on its socket,
        # and poco draws it (Pair.qml). With the helper on PATH, its own dialog shows instead.
        tether = tether.packages.${pkgs.stdenv.hostPlatform.system}.tether.overrideAttrs (old: {
          postInstall = old.postInstall + "rm $out/bin/tether-dialog\n";
        });

        # nixpkgs dropped manrope when its upstream source was pulled; this is Google Fonts' copy.
        manrope =
          pkgs.runCommand "manrope"
            {
              src = pkgs.fetchurl {
                name = "Manrope.ttf";
                url = "https://raw.githubusercontent.com/google/fonts/b31870aff700ab7a1d74fa0c6887d95beb9e0037/ofl/manrope/Manrope%5Bwght%5D.ttf";
                hash = "sha256-OuEcSdsEVaPMM+N9OA8g/bjH+LQdwHYlwXfj2HqdauY=";
              };
            }
            ''
              install -Dm444 $src $out/share/fonts/truetype/Manrope.ttf
            '';

        # With files in ~/.config/poco/override (board HCustomize), the shell runs from a folder
        # of links to its own files with yours linked over them, which pocod keeps in step. If
        # that fails to load, it starts as shipped and says so. POCO_SAFE skips the overrides.
        # The shell's QML, for poco-shell and poco-greeter.
        shell-qml = pkgs.runCommand "poco-shell-qml" { } "cp -r ${./shell} $out";

        poco-shell =
          let
            ship = self.packages.${pkgs.stdenv.hostPlatform.system}.shell-qml;
          in
          pkgs.writeShellApplication {
            name = "poco-shell";
            runtimeInputs = [ pkgs.quickshell pkgs.coreutils pkgs.libnotify ];
            text = ''
              ship=${ship}
              over=''${XDG_CONFIG_HOME:-$HOME/.config}/poco/override
              farm=''${XDG_RUNTIME_DIR:?}/poco-shell
              if [ -z "''${POCO_SAFE:-}" ] && [ -n "$(ls -A "$over" 2>/dev/null)" ]; then
                rm -rf "$farm"
                mkdir -p "$farm"
                cp -rs "$ship/." "$farm/"
                chmod -R u+w "$farm"
                cp -rsf "$over/." "$farm/"
                echo "$ship" > "$farm/.ship"
                quickshell -p "$farm" && exit 0
                rm -rf "$farm"
                notify-send -a poco -i dialog-warning "An override didn't load" "poco started with its shipped pieces. The reason is in the shell's log; fix the file in ~/.config/poco/override."
              fi
              exec quickshell -p "$ship"
            '';
          };

        # The login screen (board HLogin), for greetd to run in cage: a pocod for the login
        # screen only, and the greeter's QML.
        poco-greeter =
          let
            sys = self.packages.${pkgs.stdenv.hostPlatform.system};
          in
          pkgs.writeShellApplication {
            name = "poco-greeter";
            runtimeInputs = [ pkgs.quickshell sys.pocod ];
            text = ''
              # cage 0.3.1 has no wlr-layer-shell, so the greeter is an xdg toplevel: this
              # hides the title bar Qt would draw on it.
              export POCO_GREETER=1 XCURSOR_THEME=poco QT_WAYLAND_DISABLE_WINDOWDECORATION=1
              pocod &
              trap 'kill $!' EXIT
              quickshell -p ${sys.shell-qml}/greeter.qml
            '';
          };
      });

      homeModules.default = import ./nix/hm.nix self;
      nixosModules.default = import ./nix/nixos.nix self;

      devShells = forAll (pkgs: {
        default = pkgs.mkShell {
          packages = [
            pkgs.cargo
            pkgs.rustc
            pkgs.clippy
            pkgs.rustfmt
            pkgs.rust-analyzer
            pkgs.quickshell
            pkgs.kdePackages.qtdeclarative
            pkgs.libnotify
            pkgs.libqalculate
            pkgs.wl-clipboard
            pkgs.wlsunset
            pkgs.wtype
            pkgs.bubblewrap
            self.packages.${pkgs.stdenv.hostPlatform.system}.poco-cursors
            # tether and tetherd, for `tether bt setup` and Settings › Phone.
            self.packages.${pkgs.stdenv.hostPlatform.system}.tether
            # What pocod's package puts on its PATH for screenshots and recording, for `dev`'s pocod.
            pkgs.grim
            pkgs.wf-recorder
            pkgs.ffmpeg
            pkgs.satty
            pkgs.pulseaudio

            (pkgs.writeShellApplication {
              name = "dev";
              runtimeInputs = [ pkgs.cargo pkgs.quickshell ];
              text = ''
                root=$(git rev-parse --show-toplevel)
                if [ $# -gt 0 ]; then
                  if [ "$1" != --worktree ] || [ $# -ne 2 ]; then
                    echo "usage: dev [--worktree <name>]" >&2
                    exit 2
                  fi
                  # The main checkout's folder, also when dev runs from inside a worktree.
                  root=$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/.worktrees/$2
                  [ -d "$root" ] || { echo "dev: no worktree at $root" >&2; exit 1; }
                fi
                cargo build --quiet --manifest-path "$root/daemon/Cargo.toml"
                # The pointer's SVGs from the tree that runs, so a change to one shows on the next render.
                export POCO_CURSORS=$root/cursors

                # The installed pocod and shell (home-manager's user services) step aside while this
                # runs, and come back when it exits.
                running=()
                for unit in pocod poco-shell; do
                  if systemctl --user --quiet is-active "$unit"; then running+=("$unit"); fi
                done
                if [ ''${#running[@]} -gt 0 ]; then systemctl --user stop "''${running[@]}"; fi
                "''${CARGO_TARGET_DIR:-$root/daemon/target}/debug/pocod" &
                trap 'kill %1 2>/dev/null; if [ ''${#running[@]} -gt 0 ]; then systemctl --user start "''${running[@]}"; fi' EXIT
                quickshell -p "$root/shell"
              '';
            })
            # fish finds it on XDG_DATA_DIRS, where the dev shell puts each package's share/.
            (pkgs.writeTextDir "share/fish/vendor_completions.d/dev.fish" ''
              complete -c dev -f
              complete -c dev -l worktree -x -d "build and run .worktrees/<name>" -a "(path basename (path dirname (git rev-parse --path-format=absolute --git-common-dir 2>/dev/null))/.worktrees/*/)"
            '')

            (pkgs.writeShellApplication {
              name = "shot";
              runtimeInputs = [ pkgs.cargo pkgs.quickshell pkgs.sway pkgs.grim pkgs.dbus pkgs.libnotify pkgs.pipewire pkgs.wireplumber pkgs.wtype pkgs.libqalculate pkgs.wl-clipboard pkgs.wf-recorder pkgs.ffmpeg pkgs.pulseaudio ];
              text = ''
                if [ $# -lt 1 ]; then
                  echo "usage: shot <file.png> ['command' ...]" >&2
                  exit 2
                fi
                out=$(realpath "$1")
                shift
                root=$(git rev-parse --show-toplevel)
                cargo build --quiet --manifest-path "$root/daemon/Cargo.toml"
                bin=''${CARGO_TARGET_DIR:-$root/daemon/target}/debug

                # Short on purpose: a socket path must fit in 108 bytes.
                run=$(mktemp -d)
                bus_pid=
                trap 'kill $(jobs -p) $bus_pid 2>/dev/null; rm -rf "$run"' EXIT
                mkdir -p "$run/config/poco"
                if [ -n "''${POCO_CONFIG:-}" ]; then
                  cp "$POCO_CONFIG" "$run/config/poco/config.toml"
                fi
                export XDG_RUNTIME_DIR=$run XDG_CONFIG_HOME=$run/config XDG_STATE_HOME=$run/state XDG_DATA_HOME=$run/data
                export POCO_CURSORS=$root/cursors
                export PATH=$bin:$PATH FONTCONFIG_FILE=${pkgs.makeFontsConf { fontDirectories = [ self.packages.${pkgs.stdenv.hostPlatform.system}.manrope pkgs.jetbrains-mono pkgs.noto-fonts-color-emoji ]; }}
                # A bus with no activatable services, so nothing of the real session (portals, gvfs) starts.
                cat > "$run/bus.conf" <<EOF
                <busconfig>
                  <type>session</type>
                  <listen>unix:path=$run/bus</listen>
                  <auth>EXTERNAL</auth>
                  <policy context="default"><allow send_destination="*"/><allow eavesdrop="true"/><allow own="*"/></policy>
                </busconfig>
                EOF
                read -r DBUS_SESSION_BUS_ADDRESS bus_pid < <(dbus-daemon --config-file="$run/bus.conf" --fork --print-address=1 --print-pid=1 | paste -sd ' ')
                export DBUS_SESSION_BUS_ADDRESS

                # Audio with one silent sink at 40 %, for the volume segment and the OSD.
                pipewire > "$run/pipewire.log" 2>&1 &
                for _ in $(seq 50); do [ -S "$run/pipewire-0" ] && break; sleep 0.1; done
                wireplumber > "$run/wireplumber.log" 2>&1 &
                sleep 0.5
                pw-cli create-node adapter '{ factory.name=support.null-audio-sink node.name=poco-test media.class=Audio/Sink object.linger=1 audio.position=[FL FR] }' > /dev/null
                sleep 0.5
                wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.4

                # satie's eDP-1 is 2560x1600 at scale 1.25.
                echo 'output HEADLESS-1 resolution 2048x1280' > "$run/sway.conf"
                WLR_BACKENDS=headless WLR_RENDERER=gles2 WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128 WLR_LIBINPUT_NO_DEVICES=1 \
                  sway -c "$run/sway.conf" > "$run/sway.log" 2>&1 &
                for _ in $(seq 50); do [ -S "$run/wayland-1" ] && break; sleep 0.1; done
                [ -S "$run/wayland-1" ] || { cat "$run/sway.log" >&2; exit 1; }
                export WAYLAND_DISPLAY=wayland-1

                pocod 2> "$run/pocod.log" &
                for _ in $(seq 50); do [ -S "$run/poco.sock" ] && break; sleep 0.1; done
                QT_QPA_PLATFORM=wayland quickshell -p "$root/shell" > "$run/qs.log" 2>&1 &
                sleep 3
                # Each argument is a command line, with poco on PATH: 'poco ui surface=toast do=dismiss',
                # 'wtype -s 300 -k Down -s 300 -k Return' for keys: one wtype per sequence, since each
                # wtype is a new keyboard and Qt drops the first key after a keyboard appears.
                for cmd in "$@"; do
                  bash -c "$cmd"
                  sleep 0.8
                done
                grim "$out"
                cat "$run/pocod.log" >&2
                # Expected here: no ext-background-effect in sway, no portal on the test bus, Qt
                # complaining as wtype's keyboards come and go, and polkit refusing an agent for a
                # session that isn't this user's.
                if grep -E 'WARN|ERROR' "$run/qs.log" | grep -v -e 'ext-background-effect' -e 'host portal' -e 'wl_keyboard.leave' -e 'QWaylandTextInputv3' -e 'register listener' >&2; then exit 1; fi
              '';
            })

            (pkgs.writeShellApplication {
              name = "check";
              runtimeInputs = [ pkgs.cargo pkgs.clippy pkgs.rustfmt ];
              text = ''
                root=$(git rev-parse --show-toplevel)
                manifest=$root/daemon/Cargo.toml
                cargo fmt --manifest-path "$manifest" --check
                cargo clippy --quiet --manifest-path "$manifest" --all-targets -- -D warnings
                cargo test --quiet --manifest-path "$manifest"
                png=$(mktemp --suffix=.png)
                trap 'rm -f "$png"' EXIT
                shot "$png"
              '';
            })
          ];

          POCO_CHARS = self.packages.${pkgs.stdenv.hostPlatform.system}.chars;
          POCO_WORDNET = self.packages.${pkgs.stdenv.hostPlatform.system}.wordnet;
          POCO_XKB = "${pkgs.xkeyboard_config}/share/X11/xkb/rules/base.lst";

          MOTD = ''
            dev [--worktree <name>]  run pocod and the shell from here, in place of the installed ones
            tether bt setup          what Bluetooth still needs for the phone
            check                    format, lint, test, and load the shell headless
            shot <png> [cmd...]      render the shell headless, after running each command
          '';
          MOTD_LOGO = ''
             .--.
            |    |
             '--' o
          '';
        };
      });
    };
}
