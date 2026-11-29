{
  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixpkgs-unstable";

  outputs =
    { self, nixpkgs }:
    let
      forAll = f: nixpkgs.lib.genAttrs [ "aarch64-linux" "x86_64-linux" ] (system: f nixpkgs.legacyPackages.${system});
    in
    {
      packages = forAll (pkgs: {
        pocod = pkgs.rustPlatform.buildRustPackage {
          pname = "pocod";
          version = "0.1.0";
          src = ./daemon;
          cargoLock.lockFile = ./daemon/Cargo.lock;
          meta.mainProgram = "pocod";
        };

        poco-shell =
          pkgs.runCommand "poco-shell"
            {
              nativeBuildInputs = [ pkgs.makeWrapper ];
              meta.mainProgram = "poco-shell";
            }
            ''
              mkdir -p $out/share
              cp -r ${./shell} $out/share/poco-shell
              makeWrapper ${pkgs.quickshell}/bin/quickshell $out/bin/poco-shell --add-flags "-p $out/share/poco-shell"
            '';
      });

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

            (pkgs.writeShellApplication {
              name = "dev";
              runtimeInputs = [ pkgs.cargo pkgs.quickshell ];
              text = ''
                root=$(git rev-parse --show-toplevel)
                cargo build --quiet --manifest-path "$root/daemon/Cargo.toml"
                "$root/daemon/target/debug/pocod" &
                trap 'kill %1' EXIT
                quickshell -p "$root/shell"
              '';
            })

            (pkgs.writeShellApplication {
              name = "shot";
              runtimeInputs = [ pkgs.cargo pkgs.quickshell pkgs.sway pkgs.grim ];
              text = ''
                if [ $# -lt 1 ]; then
                  echo "usage: shot <file.png> ['op key=value' ...]" >&2
                  exit 2
                fi
                out=$(realpath "$1")
                shift
                root=$(git rev-parse --show-toplevel)
                cargo build --quiet --manifest-path "$root/daemon/Cargo.toml"

                # Short on purpose: a socket path must fit in 108 bytes.
                run=$(mktemp -d)
                trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$run"' EXIT
                mkdir -p "$run/config/poco"
                if [ -n "''${POCO_CONFIG:-}" ]; then
                  cp "$POCO_CONFIG" "$run/config/poco/config.toml"
                fi
                export XDG_RUNTIME_DIR=$run XDG_CONFIG_HOME=$run/config

                # satie's eDP-1 is 2560x1600 at scale 1.25.
                echo 'output HEADLESS-1 resolution 2048x1280' > "$run/sway.conf"
                WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
                  sway -c "$run/sway.conf" > "$run/sway.log" 2>&1 &
                for _ in $(seq 50); do [ -S "$run/wayland-1" ] && break; sleep 0.1; done
                [ -S "$run/wayland-1" ] || { cat "$run/sway.log" >&2; exit 1; }
                export WAYLAND_DISPLAY=wayland-1

                "$root/daemon/target/debug/pocod" 2> "$run/pocod.log" &
                for _ in $(seq 50); do [ -S "$run/poco.sock" ] && break; sleep 0.1; done
                QT_QPA_PLATFORM=wayland QT_QUICK_BACKEND=software quickshell -p "$root/shell" > "$run/qs.log" 2>&1 &
                sleep 3
                for op in "$@"; do
                  read -ra words <<< "$op"
                  "$root/daemon/target/debug/poco" "''${words[@]}"
                  sleep 0.8
                done
                grim "$out"
                cat "$run/pocod.log" >&2
                if grep -E 'WARN|ERROR' "$run/qs.log" >&2; then exit 1; fi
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

          MOTD = ''
            dev                 run pocod and the shell from this checkout
            check               format, lint, test, and load the shell headless
            shot <png> [op...]  render the shell headless, after running each poco op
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
