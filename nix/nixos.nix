# The NixOS module: the parts of poco that are the system's, not the user's.
# `programs.poco.portal.enable` makes poco the system dialogs (board HPortals) in niri.
self:
{ config, lib, pkgs, ... }:
let
  cfg = config.programs.poco;
  poco = self.packages.${pkgs.stdenv.hostPlatform.system};
  mine = [ "poco" ];
in
{
  options.programs.poco.portal.enable = lib.mkEnableOption "poco's file chooser, screen sharing, print and permission dialogs in niri";

  config = lib.mkIf cfg.portal.enable {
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
  };
}
