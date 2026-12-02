pragma Singleton

import QtQuick
import Quickshell

// The one context menu (board HMenus), which every surface opens through here.
// `open({entries, x, y})` shows `entries` beside the point (x, y), in screen coordinates; with
// `handle` instead of entries it shows an app's own menu (a tray item's dbusmenu).
//
// An entry is one of:
//   {tiles: [{icon, label, danger, run}]}  the common actions, as labelled tiles
//   {head: "TOOLS FOR PDF"}               a section's name
//   {sep: true}                           a line
//   {icon, label, sub, key, danger, checked, run, children}
// `children` is a list of entries, which slide in place of the menu, or a dbusmenu entry.
// `key` is the row's shortcut; a single character runs the row when pressed in the menu.
Singleton {
    id: root

    property var spec: null
    // The surface the menu came from ("strip", "window", …), so it can stay on screen.
    readonly property string from: spec?.from ?? ""

    function open(spec) {
        root.spec = spec;
    }

    function close() {
        spec = null;
    }

    // A notification's menu: mute who sent it (the summary of a chat app's message) or the app,
    // for an hour, until tomorrow morning, or until unmuted.
    function notification(n) {
        const now = Math.floor(Date.now() / 1000);
        const chat = (n.category ?? "").startsWith("im");
        const who = chat ? n.summary : "";
        const name = chat ? n.summary : n.app;
        const morning = new Date();
        morning.setDate(morning.getDate() + 1);
        morning.setHours(7, 0, 0, 0);
        const live = m => m.app === n.app && (m.until === 0 || m.until > now);
        const mutedWho = Pocod.mutes.some(m => live(m) && m.who === who);
        const mutedApp = Pocod.mutes.some(m => live(m) && m.who === "");
        const mute = (w, until) => () => Pocod.call("notif.mute", { app: n.app, who: w, until: until });
        const unmute = w => () => Pocod.call("notif.unmute", { app: n.app, who: w });
        const settings = [{ sep: true }, { icon: "sliders", label: "Notification settings", run: () => Pocod.call("ui", { surface: "settings", section: "Notifications" }) }];
        if (mutedApp)
            return [{ icon: "bell", label: "Unmute " + n.app, run: unmute("") }].concat(settings);
        if (mutedWho)
            return [{ icon: "bell", label: "Unmute " + name, run: unmute(who) }, { icon: "phone", label: "Mute all of " + n.app, run: mute("", 0) }].concat(settings);
        return [
            { icon: "bell", label: `Mute ${name} for 1 hour`, run: mute(who, now + 3600) },
            { icon: "moon", label: "Mute until tomorrow", run: mute(who, Math.floor(morning.getTime() / 1000)) },
            chat ? { icon: "phone", label: "Mute all of " + n.app, run: mute("", 0) } : { icon: "x", label: `Mute ${n.app} until I unmute it`, run: mute("", 0) }
        ].concat(settings);
    }
}
