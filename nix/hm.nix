# The home-manager module: `programs.poco.enable` runs pocod and the shell in the graphical
# session, and `programs.poco.settings` links ~/.config/poco to a writable folder.
self:
{ config, lib, pkgs, ... }:
let
  cfg = config.programs.poco;
  poco = self.packages.${pkgs.stdenv.hostPlatform.system};
in
{
  options.programs.poco = {
    enable = lib.mkEnableOption "poco shell";
    phone.enable = lib.mkEnableOption ''
      your iPhone in poco through Tether (Settings › Phone, AirPods extras). Its Bluetooth
      half needs the system set up as Tether's NixOS module does (programs.tether.bluetooth)
    '';
    settings = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/home/me/nixos/modules/desktop/poco";
      description = ''
        A writable folder to link as ~/.config/poco, such as a folder in your flake's checkout,
        so changes poco makes to config.toml land in git. A string, not a path: a path would be
        copied into the read-only store.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [
      poco.pocod
      poco.poco-shell
      poco.manrope
      pkgs.jetbrains-mono
    ]
    ++ lib.optional cfg.phone.enable poco.tether;
    fonts.fontconfig.enable = true;

    # pocod renders the theme in your colours into ~/.local/share/icons/poco, which shadows
    # this copy once it runs.
    home.pointerCursor = lib.mkDefault {
      name = "poco";
      package = poco.cursors;
      size = 24;
      gtk.enable = true;
    };

    xdg.configFile."poco" = lib.mkIf (cfg.settings != null) {
      source = config.lib.file.mkOutOfStoreSymlink cfg.settings;
    };

    systemd.user.services.pocod = {
      Unit = {
        Description = "poco daemon";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
        # dbus-broker's per-user quota can drop a busy client; keep restarting.
        StartLimitIntervalSec = 0;
      };
      Service = {
        ExecStart = "${poco.pocod}/bin/pocod";
        Restart = "always";
        RestartSec = 2;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    systemd.user.services.tetherd = lib.mkIf cfg.phone.enable {
      Unit = {
        Description = "Tether daemon, for your iPhone in poco";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${poco.tether}/bin/tetherd";
        Restart = "on-failure";
        RestartSec = 3;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    systemd.user.services.poco-shell = {
      Unit = {
        Description = "poco shell";
        PartOf = [ "graphical-session.target" ];
        After = [
          "graphical-session.target"
          "pocod.service"
        ];
        StartLimitIntervalSec = 0;
      };
      Service = {
        ExecStart = "${poco.poco-shell}/bin/poco-shell";
        Restart = "always";
        RestartSec = 2;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
