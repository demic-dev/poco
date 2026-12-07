# The NixOS module: the parts of poco that are the system's, not the user's.
# `programs.poco.portal.enable` makes poco the system dialogs (board HPortals) in niri;
# `programs.poco.greeter.enable` makes poco-greeter the login screen (board HLogin).
self:
{ config, lib, pkgs, ... }:
let
  cfg = config.programs.poco;
  poco = self.packages.${pkgs.stdenv.hostPlatform.system};
  # Forced: programs.niri maps Access and FileChooser to gtk, and two plain values conflict.
  mine = lib.mkForce [ "poco" ];
in
{
  options.programs.poco = {
    portal.enable = lib.mkEnableOption "poco's file chooser, screen sharing, print and permission dialogs in niri";
    greeter = {
      enable = lib.mkEnableOption "poco's login screen, through greetd";
      user = lib.mkOption {
        type = lib.types.str;
        example = "duck";
        description = ''
          Whose look (skin, theme, accent, wallpaper) the login screen takes. That user's pocod
          copies it to /var/lib/poco/greeter whenever it changes.
        '';
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.greeter.enable {
      services.greetd = {
        enable = true;
        settings.default_session = {
          command = "${pkgs.cage}/bin/cage -s -- ${poco.poco-greeter}/bin/poco-greeter";
          user = "greeter";
        };
      };
      # The shared look, written by the user; the last person and mode, written by the greeter.
      systemd.tmpfiles.rules = [ "d /var/lib/poco/greeter 0775 ${cfg.greeter.user} greeter -" ];
      fonts.packages = [ poco.manrope pkgs.jetbrains-mono ];
      environment.systemPackages = [ poco.cursors ];
    })
    (lib.mkIf cfg.portal.enable {
      xdg.portal = {
        enable = true;
        extraPortals = [ poco.pocod ];
        # Screenshots, settings and the rest stay with GNOME's and GTK's portals.
        config.niri = {
          default = [ "gnome" "gtk" ];
          "org.freedesktop.impl.portal.FileChooser" = mine;
          "org.freedesktop.impl.portal.AppChooser" = mine;
          "org.freedesktop.impl.portal.Access" = mine;
          "org.freedesktop.impl.portal.Account" = mine;
          "org.freedesktop.impl.portal.Background" = mine;
          "org.freedesktop.impl.portal.Print" = mine;
          "org.freedesktop.impl.portal.ScreenCast" = mine;
          "org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
          "org.freedesktop.impl.portal.Notification" = [ "gtk" ];
        };
      };
      services.dbus.packages = [ poco.pocod ];
    })
  ];
}
