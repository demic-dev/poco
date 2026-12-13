# poco shell

A keyboard-first shell for niri, on Wayland. "poco a poco": little by little.

It is two processes:

- `poco-shell` draws every surface. It is a Quickshell config in `shell/`.
- `pocod` owns the config, is the notification server and does everything that changes the system. It is in `daemon/`, with the `poco` CLI.

At the moment poco draws the wallpaper ("blooms", the desk on every board), the peek strip with its expanded panel and tray, the palette, the toasts and the volume OSD, all themed from the config.

## Run

Enter the dev shell with `nix develop` or direnv, then:

```bash
dev      # pocod and the shell from this checkout; the shell reloads on save
dev --worktree <name>   # the same, built from .worktrees/<name>
check    # format, lint, test, and load the shell headless
shot toast.png 'notify-send hello' 'poco config.set key=appearance.theme value=dark'
```

`dev` stops the installed `pocod` and `poco-shell` user services that are running, and starts them again when it exits, on Ctrl+C or otherwise. The dev shell's `PATH` has `tether` and `tetherd`, and what pocod's package gives pocod for screenshots and recording (grim, wf-recorder, ffmpeg, satty, pactl), since `dev` runs a plain cargo build. In fish, `dev --worktree <Tab>` lists the worktrees.

`shot` runs each argument as a command in a headless session (its own sway, D-Bus, PipeWire with one silent sink, and pocod, with `poco` on `PATH`), then saves a screenshot. Send keys with one `wtype` per sequence: `'wtype -s 300 -k Down -s 300 -k Return'`. `POCO_CONFIG=<file>` starts it from that config.

A shell run from a checkout instead of the Nix store marks itself: a red dot and `dev <folder>` (the worktree's name) in the strip, the Controls column, the palette's footer and the Settings title bar, and Settings › Updates & about shows `dev` beside the version.

The packages are `.#pocod` (both binaries), `.#poco-shell` (Quickshell with this config), `.#chars` (the character data pocod reads from `$POCO_CHARS`), `.#cursors` (the pointer theme, named `poco`, in calm's colours), `.#poco-cursors` (the script that renders it from `cursors/` in any colours) and `.#manrope`, the interface font, which nixpkgs no longer ships. pocod's wrapper sets `POCO_XKB` (xkeyboard-config's `base.lst`, the layout names), as it sets `POCO_CHARS`; the dev shell sets it too.

## System dialogs

pocod is a backend for xdg-desktop-portal, `org.freedesktop.impl.portal.desktop.poco` (board HPortals), and the shell draws its dialogs: open and save files (FileChooser), Open with (AppChooser), camera, microphone and location (Access), keep running in the background (Background), your name and picture (Account), print (Print, through CUPS's `lp`) and share the screen (ScreenCast). Opening and saving share one file dialog: the places, the folder, and on top the search (`~` or `/` types a path) or the name to save. Tab moves through the top field, the filter, the files and the places, then the buttons, Space picks a file, ⌫ goes up a folder. Settings' wallpaper chooser uses the same dialog. Print's More options sets the paper, the orientation and the scale. Screen sharing goes through niri's copy of Mutter's ScreenCast API, one window or one screen; the strip's privacy popup lists what is shared, each with Stop. Settings › Privacy lists the apps allowed for good and revokes them. In every dialog, Tab and shift+Tab move through its fields, lists, switches and buttons; Space or ↵ presses the focused button, ↵ anywhere else runs the main action, and Esc cancels. Screen sharing's Window and Entire screen change with ←→.

Turn it on in NixOS with the flake's `nixosModules.default` and `programs.poco.portal.enable = true;`: it adds the portal and prefers it in niri for those interfaces, leaving screenshots and settings to GNOME's portal. xdg-desktop-portal reads only the first config it finds, and the user's comes before the system's: a `~/.config/xdg-desktop-portal/portals.conf` or `niri-portals.conf` (home-manager's `xdg.portal.config`) hides this one.

What doesn't work: a dialog can't attach to the app's window (layer shell has no such thing), so it sits in the middle of the screen; Print has no preview, since the app sends the document only after the dialog; “Only this time” takes the grant back from the permission store a few seconds later, for the camera, microphone and location; the camera has no live preview (Quickshell's Qt has no camera module). niri offers no remote input and no global shortcuts, so RemoteDesktop and GlobalShortcuts aren't offered, and “Part of the screen” and a window's own sound aren't possible.

## Online accounts

Settings › Online accounts is a face for GNOME Online Accounts (board HAccounts): goa-daemon keeps the accounts and their secrets, so Evolution, Calendar, Contacts and the file chooser use them unchanged. It lists the accounts with a switch per service, removes them, and adds the ones that sign in with a password: Nextcloud (an app password), WebDAV, and IMAP and SMTP. Google, Microsoft, Exchange and Kerberos sign in through GNOME Online Accounts' own dialog, which poco can't open; add them there and they show up here.

A calendar from an .ics link (`https://`, `webcal://`) or file needs no account: Settings › Online accounts › Calendars by link adds it to Evolution Data Server, which refreshes a link every 30 minutes.

Today's events (under the month in the panel) and the palette's contacts (`people mar`) come from Evolution Data Server. Both need the services: `services.gnome.gnome-online-accounts.enable` and `services.gnome.evolution-data-server.enable` in NixOS.

## Providers

A provider is one TOML file in `~/.config/poco/providers` (board HProviders). The palette asks it when you type its prefix (a word and a space, or a symbol), and in results without a prefix unless `mixed = "prefix"`. Settings › Providers lists them with the built-in ones, shows how each answered, and edits the files. From the keyboard, the list is one Tab stop: ↑↓ choose a provider, Space turns it on or off. Files in `providers/drafts/` wait there until you review them and turn them on.

`poco provider brief` prints the format. `poco provider check FILE` checks a file and `poco provider try FILE QUERY` runs it, both through pocod.

A source runs under bubblewrap: the store and `/etc` read-only, the provider's own folder, the folders under `[permissions]`, and a `PATH` of only `sh`, the basic tools and the commands it lists. The network is off unless `permissions.network` names a host. What can't be enforced: the host itself (the network is on or off), and a command run by its full store path. Commands are split like a shell does but never run by one, so a result's text can't become a command. Describing a provider to an agent (“Describe it”, “Ask Claude Code to fix”) waits for the agents feature.

## Login screen

`poco-greeter` is the login screen (board HLogin): the lock screen's clock and sheet, run by greetd in cage, with a pocod of its own (`POCO_GREETER`) that serves only the look, the people, the modes, the last choices and restart and shut down. It shows the people with an account (uid 1000 and up, a real shell), last first, ← → to switch, and Other… to type a name (↵ or Tab moves on to the password, shift+Tab back); the modes from `/etc/poco/modes.toml` or, without one, every Wayland session file (ctrl+1…9); the field with alt+p; restart (mod+r) and shut down (mod+p). Holding shift at ↵ starts a safe session (`POCO_SAFE`, below). A mode with `account = "tv"` logs in as that account, without a password.

The greeter can't read your home, so your pocod copies the look (skin, theme, accent, motion, keycaps, wallpaper) to `/var/lib/poco/greeter` when it starts and when the look changes. Until that user has logged in once, the login screen has poco's defaults: calm, and a theme that follows the clock (light from 07:00 to 19:30). Turn it on in NixOS with `programs.poco.greeter = { enable = true; user = "you"; };` from `nixosModules.default`.

`/etc/poco/greeter.toml` takes `users = "type-name"` (list nobody) and `power_buttons = false`.

Not built: Guest (needs a throwaway account with a home in memory), big tiles for a controller, the disk password's look at boot, accessibility in the greeter, and Switch user (greetd runs one session at a time).

## Customize

Every depth ends in files under `~/.config/poco` (board HCustomize), with mod+z, a reset and Make permanent:

- **Arrange.** Right-click the open Controls column › Customize this…: move the tiles (shift+↑↓ or j k), hide any row (Space), Reset to default. It writes `control.order` and `control.hidden` in `config.toml`.
- **Inspect.** mod+shift+i, then click a piece of the strip or the Controls column: its setting and the line of `config.toml` that sets it, the QML file that draws it, and where its data comes from. ↵ opens the file in nvim, Override copies the component to start from, Reset puts the shipped one and the default back.
- **Rules.** `rules.toml`: when this, then that. Settings › Rules lists them and opens the file (with an example the first time). A rule's look and strip settings lay over `config.toml` while it holds; do not disturb and night light are put back when it stops.
- **Overrides.** A QML file in `~/.config/poco/override` at a shipped path (`override/strip/Header.qml`) replaces that file. `poco-shell` then runs from `$XDG_RUNTIME_DIR/poco-shell`, links to the shipped files with yours over them; pocod relinks as you add or remove files and Quickshell reloads. A broken override at a reload keeps what ran; at a start, the shell starts as shipped and one notification says so. `dev` runs the checkout without overrides.
- **Safe start.** With `POCO_SAFE` set (the login screen sets it when shift is held), pocod runs on the defaults and saves no setting, and `poco-shell` leaves the overrides out.

Asking an agent for a change (“Ask about it”, plans) waits for the agents feature.

Settings › Appearance has more looks: Frost (how opaque panels are), Text size (every text size but the lock screen's, 90 % to 120 %), Density (compact takes 8 px off rows in Settings, the palette and Controls) and, in Glass, Corners. Corners scales only the radii that the theme tokens name (panels, the strip, toasts, fields and rows that read them); a radius written into a piece, like a dot or a key, stays. Settings › Accessibility has Reduce transparency (opaque panels, same colours) and High contrast (muted text as strong as the text, faint text as strong as muted, lines twice as strong, panels at least 92 % opaque); together, opaque wins.

## Pointer

`cursors/` holds the pointer's 24 shapes from board HCursor, as SVG on a 32-unit grid with `@fill@`, `@line@`, `@accent@`, `@shadow@` and `@spin@` (the busy ring's angle) in place of values. pocod renders them with `poco-cursors` into `~/.local/share/icons/poco` whenever the style or the accent changes, and points niri (`cursor` in `poco.kdl`) and GTK (`cursor-theme` in dconf) at the theme `poco`. Shake to find isn't possible: niri offers no hook for it.

## Config

`~/.config/poco/config.toml`. Every key has a default, so an empty or missing file works.

```toml
[appearance]
skin = "calm"      # "calm" or "glass"
theme = "auto"     # "dark", "light" or "auto": light from 07:00 to 19:30
accent = ""        # "#RRGGBB", or "" for the skin's own
motion = "full"    # "full", "reduced" or "off"
wallpaper = ""     # a path, or "" for blooms
keys = "pc"        # keycaps: "pc" (Super, Alt, Ctrl) or "mac" (⌘ ⌥ ⌃)
font = ""          # the interface font's family, or "" for the skin's Manrope
mono = ""          # the monospace font's family, or "" for JetBrains Mono
frost = 0.5        # 0 to 1: how opaque the panels are; 0.5 is the skin's own
corners = "soft"   # Glass only: "square", "soft" or "round"; Calm is always round
text = 1.0         # 0.9 to 1.2: every text size in the shell but the lock screen's
density = "comfortable" # "comfortable" or "compact": shorter rows in Settings, the palette and Controls

[palette]
off = []           # built-in providers to leave out, by prefix: ["cb", "!"]
preview = true     # the preview pane, on screens 1100 px wide or more
position = "centre" # "centre" (30 % down the screen) or "top" (under the strip)
width = "narrow"   # "narrow" (880 px), "wide" (1200 px) or "full"
matching = "fuzzy" # "exact" (what you typed, in order), "fuzzy" (letters in order too) or "loose" (every word somewhere)
learn = true       # what you pick ranks higher next time
web = false        # a "Search the web" row, on DuckDuckGo, when nothing matches
rows = 8           # 4 to 12 results shown

[strip]
mode = "hidden"    # "hidden", "events" or "always"
edge = true        # the top edge peeks the strip
date = true        # the clock segment shows the date
names = false      # workspaces show their names (or numbers) in pills, not dots
segments = ["workspaces", "clock", "status", "unread", "media"] # what the strip shows besides the tray and the focused window
screen = "primary" # "primary" (Main display in Displays) or "focused" (the display with the focused workspace)

[region]
clock = "24"       # "24" or "12"
week = "mon"       # "mon", "sun" or "sat": the first day in the calendar

[strip.tray]
# shown = []       # tray item ids in the strip, [] for none; unset, the first four

[pointer]
size = 24          # 24, 32, 48, 64 or 96 pixels
style = "skin"     # "skin" (the skin's colours), "inverted" or "custom"
fill = "#F2D04A"   # the custom style's fill…
outline = "#0B0C0F" # …and outline
hide_typing = true # niri hides the pointer at the first key
hide_still = 1     # and after this many seconds still; 0 for never

[windows]
hot_corner = true  # the top-left corner opens niri's overview
switcher = "alt"   # niri's Alt+Tab switcher: "alt" (Alt+Tab and Mod+Tab), "mod" (Mod+Tab only), "palette" (Alt+Tab opens the palette's window list) or "off"

[keys]             # poco's shortcuts, by id (Settings › Shortcuts lists them); only the ones you changed
palette = "Mod+Space"  # niri's names for the keys; "" removes the shortcut

[activity]
cpu = 80           # an app past this share of the machine…
cpu_minutes = 2    # …for this long gets a chip in the strip
heat = 90          # °C: one notification when the hottest sensor passes it
ignore = []        # program names the CPU chip leaves alone, e.g. ["makepkg"]

[espresso]
low_battery = true # Espresso turns off at 15 % on battery
heat = true        # and above 85 °C
lock = true        # the screen still locks when idle while Espresso is on

[idle]
lock = 300         # seconds idle before the lock screen; 0 for never
suspend = 600      # before suspending, unless Espresso is on or something plays; 0 for never
dim = 120          # the screen dims to 30 % of its level after this many idle seconds; 0 for never

[characters]
skin_tone = "none" # emoji skin tone: "none", "light", "medium-light", "medium", "medium-dark" or "dark"
languages = ["en"] # whose CLDR names search finds: ["en", "it"] finds → as "freccia" too
tips = true        # one tip with the Compose keys after the third insert of a character in a day
favourites = ["—", "→", "é", "°", "✓"]  # first in `;` before you type

[translate]
url = ""           # a LibreTranslate server, "https://tools.lan"; "" turns Translate off

[define]
dictionaries = []  # "ita-eng" (FreeDict, DICT) or "wikdict:fr-en" (WikDict, StarDict); pocod downloads what is listed and removes the rest

[capture]
save = true        # false: screenshots go only to the clipboard, until the toast's save
folder = "~/Pictures/Screenshots"
name = "%Y-%m-%d_%H%M%S" # strftime
format = "png"     # "png" or "jpg"
copy = true        # a region shot goes to the clipboard too
pointer = false    # the bar's p starts on or off
video = "mp4"      # "mp4", "webm" or "gif"
fps = 60           # 30 or 60
mic = true         # the bar's m and a start on or off
system = true
countdown = 3      # seconds before a recording starts: 0, 3 or 5

[phone]
messages = true    # Tether keeps the phone's messages here; false lets another computer have them
contacts = true    # the same for contacts

[sound]
enabled = true
volume = 0.4       # of the system volume
over = false       # the volume goes up to 150 %
off = ["audio-volume-change", "device-added"]

[notifications]
toast = 6          # seconds a toast stays: 4, 6 or 10
schedule = false   # do not disturb from 22:00 to 07:00
through = ["critical"] # what still toasts during do not disturb: "critical", "alarms"

[clipboard]
keep = true        # false keeps no history and clears it
max = 100          # items kept: 10 to 500
skip_secrets = true # what a password manager marks secret is never kept
expire = 0         # seconds after which a copy leaves the history: 3600, 86400, or 0 for never
images = false     # keep copied images, up to 20 MB each and 20 of them
primary = "separate" # the middle-click selection: "separate", "merged" into the history, or "off"

[power]
saver_below = false # Power saver at 20 % on battery, back when plugged in
warn = 10          # the first battery warning: 10, 15 or 20 percent
lid = "suspend"    # closing the lid: "suspend", "lock" or "nothing"
button = "session" # the power button: "session" (the menu), "suspend", "off" or "nothing"
limit = false      # stop charging at 80 %, on a battery that has a limit

[lock]
on_suspend = true  # lock before the laptop sleeps
notifications = "count" # on the lock screen: "hide", "count" or "full"
media = true       # play and pause on the lock screen
blur = false       # the wallpaper stays blurred, not only under the password sheet

[privacy]
dot = true         # the dot in the corner while the strip is hidden
names = false      # the dot shows the app's name

[accessibility]
thick_focus = false # a 5 px focus ring instead of 3 px
solid = false      # reduce transparency: panels are opaque
contrast = false   # high contrast: stronger text and lines, panels at least 92 % opaque

[nightlight]
schedule = "sun"   # "sun" (sunset to sunrise in your time zone), "custom" or "always"
from = "19:30"     # custom: warm from…
to = "07:00"       # …until
warmth = 4000      # 1700 to 6500 kelvin, in steps of 100
tint = 0.6         # 0.2 to 1: how strong the tint is where a display can't shift its colours
```

`motion` follows HMotion's steps (100, 160, 240 and 400 ms, with its enter, exit and standard curves): `reduced` keeps the fades and drops every slide and scale, and turns niri's window animations off; `off` drops the fades too. A list keeps moving for a moment after a touchpad scroll, except with `off`. The steps live in `shell/Theme.qml`: the board's `motion.toml` and its `reduced_motion = "system"` aren't read. Two things still move on their own besides the board's two: the spinner on a button that waits, and a Wi-Fi or Bluetooth row's "Connecting…".

While the machine is busy, motion is off whatever the setting says, and Settings › Appearance › Motion reads "Paused while the machine is busy". pocod reads PSI's `some avg10` every 2 s: busy at 40 % for CPU (more work than cores) or 5 % for memory (half the memory warning), calm again once both are under 20 % and 1 %. niri's window animations don't stop. IO pressure isn't read: on satie it sits above 80 % at idle. A kernel without PSI never pauses motion.

`events` behaves as `hidden` until poco has events that peek (low battery comes later).

pocod watches the file and applies a change at once. A file with any bad value is not applied: pocod keeps the last good config and logs each problem on stderr.

## The poco CLI

`poco <op> [key=value ...]` sends one request to pocod. A value is read as JSON if it parses, else as a string. It prints nothing on success, prints the reply when it carries data, and on failure prints to stderr and exits 1.

```bash
poco config.get
poco config.set key=appearance.skin value=glass   # rewrites the file, keeping comments
poco ui surface=toast do=dismiss                  # forwarded to the shell
```

## The strip

Hidden by default. Touch the top edge (a 1 px zone; `strip.edge = false` turns it off), or run `poco ui surface=peek` (mod+b), to peek; it goes when the pointer leaves, or 4 s after the key. With `mode = "always"` it stays and windows make room for it. `strip.segments` picks which of workspaces, clock, status icons, unread count and media chip show; the tray and the focused window always do, and the order is fixed. `strip.screen` puts it on the main display (`primary`, Settings › Displays) or on the display that has niri's focused workspace (`focused`, which moves it when focus crosses displays); one strip is drawn, never one per display.

From left to right: workspaces (wide is the current one, urgent ones in the urgent colour), the focused window, the clock (`region.clock` picks 12 or 24 hours, `strip.date` the date; the calendar's week starts on `region.week`), the tray, Wi-Fi, volume and battery, and the unread count. The battery, here and on the lock screen, shows its charge in green with a bolt while plugged in, and both in yellow on Power saver; while charging, it fills up from its charge to full in steps. Clicking the clock or the count expands the strip into a panel on the calendar or the notifications, and a right click anywhere on the strip opens the column under the pointer (another right click closes it); so does `poco ui surface=panel column=notifications` (mod+n). The panel takes the keyboard, and the column your keys act on has a faint fill and a short line on top; moving the pointer into another column moves the keys there: ←→ and Tab switch column, ↑↓ move, → opens an app's group, ↵ runs the default action, ⌫ dismisses, shift+⌫ clears all, Esc or a click outside the panel closes it. With the mouse, a card's × (on hover) dismisses it, clicking a group opens it, and the "dismiss" and "clear all" hints are buttons. Toasts stay hidden while the panel is open. Opening the notifications marks them read.

While an app captures the screen, a camera or the microphone, the strip shows their icons in a chip: the screen in the urgent colour, a camera in green, the microphone in orange. Clicking it lists which app uses what. While the strip is hidden, a dot sits in the top right corner (`privacy.dot` turns it off; `privacy.names` puts the app's name beside it), over fullscreen windows too, in the colour of what is in use. With more than one, it shows each colour in turn, 3.5 s each, starting with the most telling (the screen, then a camera, then the microphone); one that starts shows at once. The shell reads screen sharing, the microphone and cameras used through PipeWire from PipeWire's active links. pocod adds the programs that hold a camera open themselves (most browsers open it over V4L2), checking `/proc` every 2 s; a camera is a `/dev/video*` that udev marks `:capture:`, which leaves out decoders such as Apple's `avd`.

Tray items show as one-colour icons. Click one to activate it, right-click for its menu, which poco draws. Right-click a status icon, the media chip or the unread count for its quick choices: Espresso's modes and how long, the headset's disconnect, Wi-Fi on or off, mute and the output, the power profile, Do not disturb and clear all, play and skip. The chip at the end of the tray (three dots while nothing is hidden, "+N" and a chevron while N items wait behind it) lists every item, and so does `poco ui surface=tray`. There ↑↓ move, ↵ activates, → opens the item's menu, and `h`, or the eye on a hovered row, moves it in or out of the strip and writes `strip.tray.shown`; the selection goes to the next row. Until you move one, the first four show.

The OSD shows volume changes at the bottom centre and goes 1.2 s after the last one. Mod with the volume keys changes the microphone instead: mod+volume up and down by 5, mod+mute mutes or unmutes it. The OSD shows it with the mic icon, crossed out while muted. A headset connecting shows there for 3 s, with its name, whether the sound moved to it, and its battery; its icon (AirPods, earbuds, headphones, a headset or a speaker) joins the strip's status while one is connected, the one the sound goes to when there are two.

## Activity

`> activity`, or ctrl+shift+esc (`poco ui surface=palette mode=activity`), lists what runs, grouped by app, busiest first, with a row of meters: CPU, memory, network and power over the last minute, and the share of the disk used. pocod reads `/proc` and `/sys` once a second while it shows. A group is a process tree inside one systemd scope or service; apps niri starts sit in their own scope. shift+↑↓ jumps 10 rows and PgUp/PgDn a page of 8; while you move, the order holds still and the numbers keep updating, and it re-sorts 3 s after your last key. The selection follows its app, so del never ends one that slid under it. ↵ shows why the selected app is busy, → its processes, Tab changes the order (CPU, Memory, Energy) and selects its top row, # is each app's place in the order, del ends it (SIGTERM; after 5 s a notification offers Force quit), shift+del forces (SIGKILL), ctrl+p pauses and resumes (SIGSTOP and SIGCONT, not the board's cgroup freeze). Another user's process asks for administrator access through `pkexec`; niri, Quickshell and pocod can't be ended from here. `sys`, or a click on a meter, shows the whole machine as cards. Energy is a label from the CPU share, not a measurement. GPU use and per-app network traffic aren't read: the GPU card says so.

Closed, pocod samples every 10 s: an app past `activity.cpu` for `activity.cpu_minutes` gets a chip in the strip (a click opens Activity on it), memory pressure (PSI `some avg10` at 10 %) sends one critical notification naming the biggest app, with End and Open Activity, and heat past `activity.heat` sends one. `> awake` lists every sleep and idle inhibitor, Espresso first; del there turns Espresso off. Frozen-window detection isn't there: niri doesn't report unresponsive windows.

## Scripts and services

`> services` (or "services" typed anywhere in the palette) lists what runs without a window, problems first: scripts, background services and login apps, each with its trigger and its state in words. The selected one shows its last 12 runs, the output of the last run, and its actions: ↵ runs a script now or restarts a service, space pauses or resumes, l shows the log since the last start with warnings tinted, e opens the script's file (a service's or login app's unit or `.desktop` file), ctrl+k lists them all in a menu, Tab changes the filter (All, Scripts, Services, At login). Space, l and e type into the filter once it holds text. Settings › Scripts & services has one switch per row: it pauses a script's schedule, and for a service or a login app it means starting with the session.

Everything here is systemd user units, read with `systemctl --user` and `journalctl --user`:

- A script is `~/.config/poco/scripts/<name>.toml`. pocod writes it as `poco-<name>.service` plus a `.timer` or `.path` in `~/.config/systemd/user`, each marked "Managed by poco", reloads systemd and enables the trigger; removing the TOML file removes them.

  ```toml
  run = "~/bin/backup-photos.sh"
  when = "daily 02:00"   # "every 10m", "every 2h", "login" or "path:~/Downloads"
  catch_up = true        # a missed daily run catches up after the laptop wakes
  keep_awake = false     # true wraps the run in systemd-inhibit --what=sleep
  only_if = ["ac-power"] # the only condition built
  ```

  The board's `access` sandboxing, `wifi:home`, `notify` and the schedule form in Settings aren't built.
- Services are the user units whose file is under `~/.config/systemd/user`, which is where Home Manager puts them; poco's and niri's own are left out. The rest count as system parts.
- Login apps are the units systemd's XDG autostart generator makes. Switching one off writes a copy of its `.desktop` file with `Hidden=true` to `~/.config/autostart`.

pocod checks every 30 s, not through an `OnFailure` hook: one notification when a unit starts failing (its last line of output, with Show log and Pause), one when it works again. A service stuck restarting gets a chip in the strip until it settles.

## When things go wrong

Each problem gets one notification, which updates in place and goes away by itself when the problem does (board HEdge):

- **Battery.** On battery, the strip's percentage turns the urgent colour at 10 % and says how many minutes are left. One notification at 10 % (`power.warn`: 10, 15 or 20; with Battery saver) dims the screen a step; it updates at 5 %; at 3 % pocod hibernates through logind, or suspends where hibernation isn't set up. Espresso already turns itself off at 15 %. With `power.saver_below`, pocod puts the laptop on Power saver at 20 % on battery and back on the profile it replaced once the charger is in. Only pocod in a niri session does this, never the headless checks, which share the laptop's battery.
- **A sign-in page.** When NetworkManager's connectivity check finds a captive portal, one notification offers to open it: `http://neverssl.com/` in your browser, which the portal redirects. The board's separate cookie-less window isn't built.
- **An app crashes.** pocod follows the journal for systemd-coredump's message about your programs: Reopen runs its command line again, Details opens `coredumpctl info` in a terminal. Reading it needs access to the journal's coredump entries.
- **Disk almost full.** One notification below 10 GB free on `/`, updated below 4 GB, cleared above 12 GB. See what's big opens your home folder, Empty trash empties `~/.local/share/Trash` and says how much it holds.
- **A broken config.toml.** The shell keeps the last good config, as before, and a notification names the line when TOML says it: Open at line N opens it in `$VISUAL` or `$EDITOR` in a terminal (else with `xdg-open`), Undo the change writes back the last version that loaded. Fixing the file clears it.
- **A monitor is unplugged.** A card in the middle of the screen for 3 seconds says how many workspaces moved; niri moves them back when it returns. No history entry.
- **Headphones drop.** Whatever plays pauses the moment a Bluetooth headset disconnects, instead of moving to the speakers, and a notification offers Play on speakers and Reconnect.

No network shows only in the strip's Wi-Fi icon: nothing in poco needs the internet yet, so there is nothing to queue.

## Menus

Every menu poco draws is the same one: tray menus, the strip's chips, notifications (a right click on a toast, a card in the panel or a row of `!`), palette rows and the window menu. It opens beside the pointer and flips near the screen's edges; the Menu key or shift+F10 opens it at the selected row instead. Tiles on top hold the common actions, Close and Trash in the warm colour. Any letter filters the menu, submenus included, and ↵ runs the first match; a row's own one-character key (Espresso's 0 1 2) runs it. A submenu slides in place with a back row on top: → or ↵ opens it, ← or ⌫ comes back. Esc backs out, then closes; so does a click outside. A filter on a tray menu searches only the level you are on, since an app sends its submenus only when they open.

`poco ui surface=menu of=window` (mod+m) opens the focused window's menu: float or tile, full screen, close, move to another workspace on its screen (its number runs it), swap with the next window, move to the other screen, and its app id and PID. It talks to niri over its socket. niri can't bind mod+right-click, so there is no pointer way in. pocod's `poco.kdl` binds mod+m, which takes it from a bind of your own in `config.kdl`, unless you change the keys in Settings › Shortcuts.

A notification's menu mutes who sent it (the summary of a chat app's message, `im.*`) or the whole app, for an hour, until 07:00 tomorrow, or until you unmute it from the same menu. Muted notifications go to the history without a toast or a sound. pocod keeps the mutes in `~/.local/state/poco/mutes.json`.

GTK apps draw their own menus. pocod's `gtk-3.0/poco.css` and `gtk-4.0/poco.css` give them poco's surface, radius, row height and hover. Qt apps get the colours of `qt6ct/colors/poco.conf` only: the board's Kvantum style isn't there. Searching an app's menu bar from the palette (`menu `) isn't built: niri has no app-menu protocol.

## Controls

The panel's third column, opened with `poco ui surface=panel column=controls` (mod+c) or a right click on the strip. Paired toggles for Wi-Fi, Bluetooth, Do not disturb, Power, Espresso and Night light; the phone, while one is paired (see [Phone](#phone)); sliders for volume (with its output device), the microphone (with its input) and brightness; the player, while one exists. ↑↓ and ←→ move, Space toggles (Power cycles saver, balanced, performance), ↵ opens a list in place, ←→ on a slider changes it by 5 and shift+←→ by 1, Esc comes back. A list takes the column's height and scrolls, so the panel keeps its size as a list grows.

Each status icon in the strip opens its own list in a popup under it, as the media chip opens the player: the headset or speaker opens Bluetooth, the Wi-Fi icon Wi-Fi, the speaker Output with a volume slider, the battery Power, the cup (shown while Espresso is on) Espresso. The popup is as tall as its list, up to 500 px; a longer list scrolls inside it. The same icon again, a click outside or Esc closes it.

- Wi-Fi: a switch, then networks by signal in two parts: Saved networks, and Other networks once scanning has started ("None yet" beside the heading while it looks, "None found" after). Scan or ctrl+r starts scanning, and so do 5 s with the list open: Quickshell's scanner then runs until the list closes, listing networks that aren't saved (it hides them otherwise) and rescanning now and then. The button says "Scanning…" until NetworkManager has the new list (`wifi.scan` replies then, or after 15 s), then Rescan. ↵ joins a network, asking for the password in place when the network is new; ctrl+↵ forgets it. A row says "Joining…" while it joins, and why it failed: "Wrong password" (which asks again), "Out of range", "No answer" or "Couldn't join". NetworkManager picks WPA2 or WPA3 from the network. Enterprise networks need `nmcli`.
- Bluetooth: a switch, AirPods (see [Headphones](#headphones)), My devices, then Nearby once a search has started ("No devices yet" beside the heading while it looks, "None found" after). Search or ctrl+r searches for 30 s (`bt.discover`), and so do 5 s with the list open. ↵ connects or disconnects a paired device, and pairs, trusts and connects one nearby (`bt.pair`). A row says "Connecting…", "Disconnecting…" or "Pairing…" while it waits, and why it failed: "Not in range", "Pairing refused", "No answer" or "Couldn't connect". pocod is BlueZ's default pairing agent: a device that shows a code asks "Pair with …?" with the code, Pair or ↵ accepts, Cancel or Esc refuses, and no answer in 30 s refuses; a keyboard shows the code to type on it. Devices that need a PIN typed on the laptop can't pair here. On the AirPods' listening mode ←→ steps it; ↵ or Space switches ear detection.
- Power: the battery's charge and time left or to full, and the power modes (Power saver, Balanced, Performance where the laptop has it); ↵ picks one.
- Espresso: Off, Espresso (no idle sleep) or Double espresso (no lid sleep either), until you turn it off, for 1 or 3 hours, or while plugged in. pocod holds a logind inhibitor, visible in `systemd-inhibit --list` as "poco: Espresso", and releases it at the end, at 15 % battery or above 85 °C. A restart of pocod keeps it on: pocod saves it in `~/.local/state/poco/espresso.json` and takes the inhibitor again as it starts, with the same end time. Unplugging on Double espresso asks once; with "While plugged in" it drops to Espresso by itself. A cup among the strip's status icons shows it's on; clicking it opens this list.
- Night light runs `wlsunset` at `nightlight.warmth` kelvin. With `nightlight.schedule = "sun"` it follows sunset and sunrise at the coordinates of your time zone (`/etc/localtime`, looked up in tzdata's `zone.tab`, so a city's zone, not where you are); without coordinates, or with `"custom"`, it is warm from `nightlight.from` to `nightlight.to`; with `"always"` it holds `nightlight.warmth` all day. Changing these while it runs restarts it. Where niri can't set a display's gamma (Apple silicon: its display driver has no gamma table) wlsunset changes nothing, so the shell lays a warm tint over that display instead (`shell/NightTint.qml`), at the temperature wlsunset computes and `nightlight.tint` strong; Settings › Displays shows the Tint slider once night light has met such a display. Moving the Warmth or Tint slider shows the result at once, whatever the schedule and even with night light off (pocod's `nightlight.preview`), until 3 s after the last move. A tint can't multiply the picture: white lands partway to the warm white and blacks lift. The pointer isn't tinted, screenshots and recordings include the tint, a fullscreen window under it can't scan out directly, and Poco panels mapped after it may sit above it untinted.
- Output and Input: the audio sinks or sources; ↵ makes one the default. Output puts connected AirPods first, in their own section, then Other outputs. Space on the microphone slider mutes it.

All of it goes through pocod: NetworkManager, BlueZ, logind (brightness, Espresso) and power-profiles-daemon over the system bus, `wpctl` for audio. The OSD shows brightness, keyboard backlight and the microphone changed by `poco brightness.step by=5`, `poco kbd.step by=5`, `poco volume.step input=true by=5` and `poco volume.mute input=true`.

## Lock and session

`poco session.lock` (mod+l), `loginctl lock-session`, idle (`idle.lock`) and every suspend lock the screen. At rest it shows only the clock on the wallpaper; the first key slides the sheet up and is typed into the field. ↵ unlocks through PAM, alt+p shows the password for 5 s, Esc clears the field, then hides the sheet, then turns the displays off. A wrong password turns the ring red for 2 s; after five, the field rests for 30 s. Play and pause, suspend (mod+s) and power off (mod+p) work without unlocking.

The lock screen appears and goes at once: under ext-session-lock niri draws nothing of the desktop, so HMotion's blur and fade over it can't be drawn. Inside, the clock moves to the corner in the `slow` step (240 ms).

Before the laptop sleeps, pocod holds a logind delay inhibitor, shows the lock screen and lets the suspend go on once the lock is up, or after 2 s. With `lock.on_suspend = false` it doesn't lock.

On the lock screen, `lock.notifications` shows nothing, the unread count (the default, never message content) or the count with the app and summary of the three newest unread; `lock.media` shows the play and pause chip; `lock.blur` keeps the wallpaper blurred at rest, not only under the password sheet.

While a player plays (MPRIS), idle doesn't suspend: after `idle.suspend` the displays turn off instead, and the laptop suspends `idle.suspend` after the playing stops. The lock still comes after `idle.lock`. An app that plays without MPRIS doesn't count.

`poco ui surface=session` (mod+esc) opens the session menu: Lock and Suspend run at once; Log out, Restart and Shut down ask for ↵ again. L, S, O, R and P pick by initial. Tab and shift+Tab move like ↓ and ↑.

poco is the polkit agent: the administrator dialog dims the whole screen, the strip included, and asks for the password; Tab moves through the field, the button, Details and Cancel; Details shows the polkit action. Unlike the board's plan, the agent lives in the shell, through Quickshell's PolkitAgent and polkit's own agent library: restarting the shell cancels an open request, and the app asks again. Only one agent can run per session, so noctalia's has to be off.

## Media

One player for every app that plays, over MPRIS; the active one is the one that played last. A chip beside the clock shows the track while something plays or is paused; clicking it opens the full player under the chip, and `poco ui surface=player` (mod+.) or "Player" in the palette opens it centred at the top. Space plays or pauses, ←→ seek 5 s, shift+←→ change track, ↑↓ change the app's own volume, `s` shuffles, `r` repeats, Tab and shift+Tab move to the next and the previous player. ↵, a click on the app's name, or Go to app on the player in Controls goes to the app: its window when one matches the player's desktop entry or name, otherwise MPRIS Raise, which the compositor may refuse to focus. Media keys run `poco ui surface=media do=toggle|next|prev`, and the OSD says what happened. These are requests to the app, so they go straight to it, not through pocod.

## Sounds

pocod plays freedesktop event sounds with `pw-play`, at `sound.volume` of the system volume: a chat message (a notification whose category starts with `im`), a critical notification, the charger going in or out, and each `volume.step` on the output (off by default). Do not disturb silences all but critical ones and the volume tick. With `sound.over`, `volume.set` and `volume.step` on the output go up to 150 % (the microphone and the Controls sliders stay at 100 %). Sounds listed in `sound.off` never play.

## Settings

`poco ui surface=settings` (or `section=Sound`), "Settings" in the palette, or the sliders button beside the Controls title in the expanded strip opens the Settings window. Changes go straight to `config.toml` through pocod, with no Save button. Keys: ctrl+f searches, ctrl+PgUp/PgDn change section, Tab and shift+Tab move through everything you can click but full screen and close, in reading order, ↑↓ move between rows, ←→ change a choice, Space or ↵ toggles, ctrl+c copies the focused row's config key, ctrl+z undoes the last change. A text field saves when you leave it (Tab, ↵ or a click elsewhere) and Esc puts back what it held; a value `config.toml` can't take goes back, and the row says why. In the sign-in and calendar forms, ↵ in any field sends the form. Dimmed rows aren't built yet. Voice, Agents and Usage show why they are off, and Phone says when Tether isn't running.

Settings › Network & Bluetooth, Wi-Fi column: the switch, the network you are on (with its security), Saved networks (three, then "All known networks"), and Other networks. Search (`wifi.scan`) lists the networks that aren't saved, by signal: an open one joins at once, any other opens its join page, and WEP and LEAP say "Not supported" (neither the hardware nor iwd does them). "Other network…" joins a hidden one: its name, then None, WPA2 or WPA3, WPA3 only or Enterprise. The join page asks for the password and says "Wrong password", "No answer" or "Couldn't join" (`wifi.connect` with `hidden`, `security`, `psk`). Enterprise asks for the method (PEAP, TTLS or TLS, which iwd has), the inner method, username and password, an anonymous identity, a CA certificate path and the server domain; TLS asks for a client certificate, a private key and its password. pocod reads the files and gives NetworkManager their bytes (`wifi.connect` with `eap`), since `iwd.service` has `ProtectHome=yes` and can't read a file under your home. Without a CA certificate any server can pose as the network, and the form says so. Eduroam's own profiles aren't downloaded: pick the CA file by hand.

A saved network's page (`wifi.details`, `wifi.set`): Join, "Join automatically" and "Metered connection" (`connection.metered`); while joined, Connection (security, IP address, router, DNS, IPv6, speed and band, and the Wi-Fi address, "Private address" when its locally administered bit is set); IP settings (Automatic or Manual IPv4 with address and router, DNS Automatic or Manual with servers); for an enterprise network, Sign-in with "Change sign-in…"; and Forget. `wifi.set` takes `ipv4.method`, `ipv4.addresses`, `ipv4.gateway`, `ipv4.dns`, `ipv4.ignore-auto-dns` and `connection.metered`, runs `nmcli connection modify <uuid>` (changing a profile over D-Bus needs the secrets too, as `wifi.autojoin` does with `connection.autoconnect`) and, while the network is active, `Reapply` on the device, so the link isn't dropped. Where NetworkManager's `dns` is `none` (NixOS `networking.networkmanager.dns = "none"`), per-connection DNS has no effect, so the DNS rows are dimmed and the page shows what `/etc/resolv.conf` lists. With `wifi.backend = "iwd"` NetworkManager's `cloned-mac-address` has no effect either: the page shows the address in use, and only iwd's `[General] AddressRandomization` changes it (NixOS: `networking.wireless.iwd.settings.General.AddressRandomization = "network"`). WPS isn't built: under iwd NetworkManager has none, and WPA3 forbids it.

Bluetooth column: the switch, "Visible to others", My devices (three, then "All devices"), and Nearby devices, where Search (`bt.discover`, 30 s) lists what is in range and a click pairs (`bt.pair`). The pairing question shows above the nearby devices as in the control center ("Pair with …?" and the code, Pair and Cancel; `bt.answer`). "Visible to others" makes the laptop discoverable (`bt.discoverable`) and turns it off again when you leave the page or close Settings; BlueZ's own 180 s timeout ends it if pocod can't.

A choice from a short list (2 to 12 options: a resolution, a refresh rate, a default app) opens over its row with the current value on it: ↑↓ and Home/End move, a letter jumps to the next option starting with it, ↵ chooses, Esc closes; a choice with one option is plain text. A long list (a font, a layout, a time zone) opens its own page: ↑↓ move, ↵ chooses and goes back, Esc goes back, and a search field takes the keys first (↓ moves into the list). A choice of 2 to 4 short options poco knows (Scale, Power profile) is a button group; a longer one, one with long labels or one the system supplies is a picker. Region & language › Time zone asks timedated, which asks for your password through poco's agent; it refuses when NixOS sets `time.timeZone`. Language and Formats show `LANG` and `LC_TIME`, which NixOS sets. Updates & about › Your config has Export (a `.tar.gz` of `~/.config/poco`, `override/` included, through poco's own save dialog, in Downloads), Import (an archive whose `config.toml` loads; it unpacks over the folder, deletes nothing, and the folder is backed up first) and Reset (the first press asks, the second empties `config.toml` down to its comments; providers, scripts and rules stay). Backups go to `~/.local/state/poco/backup-<unix time>.tar.gz`.

Power › Lid closed and Power button work through niri: `poco.kdl` binds `XF86PowerOff` (`poco power.button`) and a `lid-close` switch event (`poco lid.close`), and while a niri session runs, pocod holds logind's `handle-power-key` inhibitor, and `handle-lid-switch` unless the lid is set to suspend, which logind does itself. A docked laptop (logind's `Docked`) isn't locked by the lid. "Stop charging at 80%" writes `charge_control_end_threshold` of the first battery that has one; the file is root-only, so NixOS gives the `users` group write access with a udev rule (`services.udev.extraRules` in the host's hardware module), and the row says when the write is refused or the battery has no limit.

### Default apps

Settings › Default apps sets what opens files and links: Terminal (`xdg-terminals.list`, first line), Browser, Files, Text editor, Mail, Images, Video and PDF (`mimeapps.list`, `[Default Applications]`). Each row lists the apps whose `.desktop` file names the row's type, from `$XDG_DATA_HOME` and `$XDG_DATA_DIRS`. pocod writes the files in `$XDG_CONFIG_HOME` through their links, with a temp file renamed over the target, since `xdg-mime` replaces a link with a plain file. A link into the Nix store can't be written: the page says so. Link both files out of the store, as for `config.kdl`:

```nix
xdg.configFile."mimeapps.list".source =
  config.lib.file.mkOutOfStoreSymlink "/home/me/nixos/modules/desktop/mimeapps.list";
```

Make permanent covers both files when they live in the same repo as `~/.config/poco`, and names them `default apps` and `terminal`. The "Always" choice of the app chooser dialog writes the same file.

### niri's settings

Some rows edit niri's own `config.kdl` in place, through pocod's `niri.set` op: Keyboard (repeat delay and rate, Compose key, Caps Lock, Num Lock, a layout per window, the layouts: `input keyboard xkb layout`, put in order by dragging a row (or Alt+↑ ↓), added and removed in the Keyboard layouts list, switched with mod+shift+space, which `poco.kdl` binds to `switch-layout "next"`; names come from xkeyboard-config's `base.lst`, in `$POCO_XKB`; refused when the file sets `variant`), Mouse & touchpad (speed, acceleration, tap, natural scrolling, left-handed, right click, off while typing) and Workspaces & windows (corner radius, gaps, focus ring, centering, focus follows mouse, and the workspaces below). pocod changes only the line of that setting and keeps every other byte, comment and blank line, checks the result with `niri validate`, and then renames it over the file, so niri reloads it at once and a refused change leaves the file alone: the row shows niri's own message. A setting the file doesn't mention shows niri's default, and an `off` or `false` removes its line. Sliders write when you let go. mod+z undoes these changes too.

The file is the one at `$NIRI_CONFIG`, else `$XDG_CONFIG_HOME/niri/config.kdl`, followed through links. When it can't be written, the rows show the reason in a note and refuse a change: "In the Nix store: link config.kdl out of the store to change it here" (a Home Manager `xdg.configFile` copy), "niri has no config.kdl" (poco won't create one: it would replace niri's built-in config and its binds), or the folder is read-only. To edit it from Settings, link the file to your checkout, as `~/.config/poco` is:

```nix
xdg.configFile."niri/config.kdl".source =
  config.lib.file.mkOutOfStoreSymlink "/home/me/nixos/modules/desktop/niri/config.kdl";
```

A node that shares its line with another (`gaps 8; center-focused-column "never"`) is refused with that message; split the line. `niri/poco.kdl` stays pocod's own file. It sets only the colours of the focus ring and border in `layout`, and no `input` section, so it never replaces your touchpad or xkb blocks.

### Displays

Settings › Displays draws niri's outputs where they sit (from niri's `Outputs` request, so it needs a running niri; without one the page says so). A click picks one, and dragging moves it to the closest edge of another; ←→ pick one with the keyboard and shift+arrows move it past the nearest other output. Identify (`poco ui surface=identify`) shows each screen's number for 2 s, numbered left to right as the cards are. The picked output has Resolution, Scale (1×, 1.25×, 1.5×, 2×), Refresh rate, Variable refresh (when the monitor supports it) and, with two or more outputs, Main display.

A new resolution, refresh rate or scale is applied at once with `niri msg output`, a temporary change, and the page asks "Keep these settings?" for 15 s: ↵ or Keep (on the right of one row, with Go back on its left; ←→ move between them) writes it to the `output` block of `config.kdl`, and Go back, Esc or the 15 s without an answer put the old mode and scale back. Another change in that time restarts the 15 s and still goes back to what the first one found. pocod forgets the question when it restarts; `niri msg output <name> scale auto` puts a scale back by hand. A temporary change lasts until niri reloads that output's config.

Variable refresh, a dragged position and Main display skip the question and are written to the output's block (`variable-refresh-rate`, `position x=… y=…`, `focus-at-startup`), which niri reloads at once. Main display is niri's `focus-at-startup`: it takes the flag from the other outputs. pocod writes only the outputs it changes, so an output without a `position` line stays where niri puts it. mod+z undoes a kept change and these.

Workspaces & windows lists the named workspaces of `config.kdl` (the `workspace "name"` lines). The rows are put in order by dragging (or Alt+↑ ↓, Alt+Home or End), and each shows the keys of its `focus-workspace` bind. A row opens in place: Name renames it (the `focus-workspace`, `move-column-to-workspace`, `move-window-to-workspace` and `open-on-workspace` nodes that name it by their first argument follow), Open on display sets its `open-on-output`, and Remove removes it (binds and rules that name it stay). Add a workspace adds a line. niri adds and removes unnamed workspaces itself, so those aren't settings. mod+z undoes an add, a rename, a move and a display, not a removal. With `strip.names`, the strip shows a pill with each workspace's name, or its number, instead of a dot.

### Shortcuts

Settings › Shortcuts lists poco's keys (from `daemon/src/keys.rs`, the table `poco.kdl`'s binds are written from) and, under "niri, in config.kdl", the binds of niri's own file. The Filter field matches a name, an action or keys; "Show conflicts (n)" lists only the keys that two binds share. ↵ or a click on a row records new keys: the row says "Press keys…", and the next combination is saved at once (poco's go to `[keys]` in `config.toml`, as the id and niri's name for the keys; a combination equal to the default removes the entry; niri's own binds are renamed in `config.kdl`, keeping their action and properties, through `niri.bind`). ⌫ removes the shortcut, which for a poco key writes `""`, and for a niri bind deletes its line; Esc, or leaving the row, cancels. A combination needs mod, ctrl or alt, except F1 to F24, Print, Pause and Insert. While it records, the window asks niri for its keyboard shortcut inhibitor so niri's own binds reach it; if niri doesn't grant it, the row says so, and the keys niri binds can't be recorded.

A combination another bind has isn't saved: the row says what has it. Over a `config.kdl` bind, ↵ keeps it (poco's bind wins, since `poco.kdl` comes last; niri has no "keep both"); over another poco key, ↵ moves the keys there and the other one is left with none. A niri bind can't take keys a poco key has. mod+z undoes a recording, and a niri bind's removal puts its lines back where they were. Media keys can't be recorded from a window: set them in `config.toml` by hand. Super and Mod are the same key.

### Make permanent

When `~/.config/poco` is (or links to) a folder inside a git repo, the Settings title bar shows "Make permanent" with the number of settings changed since the last commit, counted by comparing `config.toml` with `HEAD`, so hand edits count too. It covers niri's `config.kdl` as well when that file is writable and lives in the same repo (see "niri's settings"), and names its changes the same way (`touchpad tap`, `layout gaps`, or `niri config` for an edit by hand elsewhere in the file). It opens a popover with the files and a message naming the changes (`settings: accent, idle lock`): ↵ commits only those files, Esc closes, d shows the diff (`git diff HEAD` of those files) under the files and hides it again, h rewords, Tab moves between the message and these keys. The arrow beside it runs `git push` and shows how many commits wait. The notification after a commit offers Undo while it is local; a rejected push offers "Pull and push" (`git pull --rebase`, then push). The palette has "Make permanent" and "Push settings". With no repo, the button doesn't show.

## Undo

mod+z undoes the last thing the shell did through pocod, and mod+shift+z does it again: settings changes, the do not disturb, Wi-Fi, Bluetooth, night light and Espresso toggles, notifications removed or cleared, and a screenshot deleted. pocod keeps the last 20 for 30 minutes, in memory. A pill at the bottom says what came back. `> undo` in the palette lists them; a row undoes everything down to it. ctrl+z in Settings is the same undo. What happens inside an app is the app's own ctrl+z.

## Screenshots and recording

The capture bar (`poco ui surface=capture`, `kind=video`; Print, or "Screenshot" and "Record the screen" in the palette): Tab switches screenshot and video, 1 2 3 pick region, window or screen, d and p set delay and pointer, m and a set mic and system audio, ↵ captures, Esc closes. Pointer, mic and system audio are `capture.pointer`, `capture.mic` and `capture.system` in `config.toml`, so the bar and Settings › Screenshots & recording show the same choice; the delay lasts until the shell restarts.

- Region opens the selector first: drag to draw, a handle to resize, inside to move; arrows move by 10 px (alt for 1 px), shift+arrows resize, ↵ takes it, Esc goes back to the bar. The label shows size and position in real pixels. Snapping to a window isn't there: Quickshell has no window geometry on niri.
- A delay counts down on screen first; Esc cancels. A recording counts down `capture.countdown` seconds.
- A region is taken with grim, a window or a screen by niri (`screenshot-window`, `screenshot-screen` with a path), which draws a window whole even when something covers it. niri also copies those two to the clipboard, whatever `capture.copy` says. grim writes PNG and JPEG, not the board's WebP.
- A screenshot goes to `capture.folder` as `capture.name` (strftime), and to the clipboard. The "done" toast offers edit (satty), folder and delete; delete moves it to the trash, and mod+z puts it back. With `capture.save = false` (Settings: Save automatically) it goes only to the clipboard, and the toast's save keeps it.
- While the toast shows, the toast keys are its own: mod+↵ edit (or play), mod+shift+↵ folder (or save), mod+⌫ delete, mod+shift+c copy a recording's path. mod+o, the board's key for folder, is niri's overview.
- Recording a window works for a floating one only: niri doesn't say where a tiled window is, so the bar comes back and says so.
- Recording is wf-recorder, into `~/Videos` as `2026-12-04 14-32.mp4`, at `capture.fps`. wf-recorder takes one audio source: with both the microphone and the system sound on, pocod loops them into a null sink (`pactl load-module`) and records that. The chip at the top right stays for the whole recording; mod+shift+p pauses and resumes, mod+shift+r stops. wf-recorder can't pause, so each pause ends a stretch and stop joins them with ffmpeg; WebM and GIF are converted from that at the end.
- If pocod can't capture, the bar comes back and says why.

Keys in `poco.kdl`: Print opens the bar, shift+Print and mod+shift+s take a region now, alt+Print the focused window, mod+shift+r starts or stops a recording (`poco capture.toggle`), mod+shift+p pauses it (`poco capture.pause`). They replace any of your own binds on the same keys, since `poco.kdl` comes last, unless you change them in Settings › Shortcuts.

## Phone

Your iPhone, through [Tether](https://github.com/zackb/tether) (board HContinuity). pocod follows tetherd's socket (`$XDG_RUNTIME_DIR/tether/tetherd.sock`) and shows one phone: the one paired over Bluetooth, together with the devices Tether trusts over Wi-Fi. Android through KDE Connect isn't built.

- Turn it on with `programs.poco.phone.enable` (see [Home Manager](#home-manager)), which runs tetherd as a user service. The flake's `tether` package leaves out Tether's own pairing dialog, so tetherd asks poco instead. Messages, notifications and contacts come over Bluetooth and need the system set up for Tether, as its NixOS module does: `programs.tether = { enable = true; package = inputs.poco.packages.${pkgs.system}.tether; bluetooth.enable = true; wifi.enable = true; wifi.openFirewall = true; };`. Use the same package there, or Tether's dialog comes back from your `PATH`.
- Pairing (`poco ui surface=pair`, "Pair a phone" in the palette or Settings › Phone): iPhones asking over Wi-Fi (open Tether on the phone, on the same network) and iPhones Bluetooth sees nearby. A Wi-Fi request was already accepted on the phone, so Pair trusts it; over Bluetooth both screens show the same code to compare. Then what to share; clipboard starts off. Keys: ↑↓ and ↵, Tab to the buttons, Esc rejects or closes, Space switches.
- Settings › Phone: the phone, how it's linked, its battery, Send files (through the file chooser portal), and switches for Messages and Contacts (`phone.messages`, `phone.contacts`: off releases them so another computer can have them), Notifications and Clipboard (Tether's own settings). Files and one-time codes are always on in Tether. What Tether can't do is listed: ringing the phone, browsing its files, remote input. Unpair forgets the phone on this side.
- The control center shows the phone under the toggles, with buttons for what its links allow: Messages over Bluetooth (Tether's own window, `tether-gtk --messages`), and over Wi-Fi Send file and Clipboard (sends this computer's clipboard now); over Bluetooth alone, Contacts in their place. A file dropped on the card is sent. The palette has "Send a file to …" and "Send the clipboard to …" while the phone is on Wi-Fi. Settings › Phone says when sending needs Wi-Fi.
- Over Bluetooth, the iPhone's battery comes from the hands-free indicator in 20% steps (BlueZ's `BattChg`, 0 to 5), so it shows as a range, "60–80%".
- The phone's messages and notifications are Tether's own notifications, through pocod's notification server, so do not disturb, mutes and the history apply. A message has a reply field (see [Notifications](#notifications)); a one-time code shows big with Copy.

## Headphones

Settings › Network & Bluetooth › a headset (board HHeadphones): a card with the board's drawing (earbuds, or over-ear headphones; a speaker shows its icon), its link and battery, then connect, Microphone for calls, Sound quality, and Forget (`bt.forget`, which removes the pairing).

- Microphone for calls is WirePlumber's `bluetooth.autoswitch-to-headset-profile` (`wpctl settings --save`), so it holds for every headset: This computer keeps music at full quality.
- Sound quality lists the headset's A2DP codecs from its card in PipeWire (`pw-dump`) and picks one with `wpctl set-profile`.
- AirPods get their extras from Tether (its AirPods support is opt-in: the page offers to turn it on): battery per bud and the case, listening mode (off, transparency, adaptive, noise cancel) and ear detection, which pauses when a bud comes out. Conversational awareness isn't offered by Tether. Tether holds the AirPods' channel, so LibrePods and Tether can't both run for them.
- The control center's Bluetooth and Output lists show AirPods in a section of their own, above the rest: the pair, with its battery under the name (each bud's and the case's while Tether reaches them, else BlueZ's one figure), then, while Tether reaches them, Listening mode and Ear detection. A pair counts as AirPods when Tether reports it or its name contains "AirPods". Other headsets show their battery in their row. A change waits on the AirPods: the chosen option shows at once and pulses until they report it.
- A device's icon says what it is, everywhere it shows: AirPods (as above), earbuds (an audio device whose name has "buds", "pods" or "WF-"), a headset or headphones (BlueZ's `audio-headset` or `audio-headphones`, from the device's class), or a speaker (BlueZ's `audio-card`: loudspeakers, portable, car and hi-fi). An output that isn't Bluetooth is a monitor (HDMI), a headset or headphones by its name, else a speaker. The rule is in `shell/Devices.qml`.
- A headset connecting shows in the OSD (see [The strip](#the-strip)), with its battery; for AirPods each bud's and the listening mode.
- pocod checks connected headsets' batteries every minute and posts one notification when one reaches 10%, or one AirPod does; it warns again only after it has charged above that. BlueZ reports headset batteries only with `General.Experimental = true` in its settings (`hardware.bluetooth.settings` on NixOS).

## Themes for other apps

pocod writes these from the skin, the theme and the accent, and rewrites a file only when its text changes. "auto" turns light at 07:00 and dark at 19:30.

| File under `~/.config` | For | How the app picks it up |
|---|---|---|
| `gtk-3.0/poco.css`, `gtk-4.0/poco.css` | GTK and libadwaita colours, and menus shaped as poco's | `@import url("poco.css");` in `gtk.css` |
| `ghostty/themes/poco` | Ghostty, and the terminal tools inside it | `theme = poco`; pocod sends SIGUSR2 to reload |
| `zathura/pocorc` | zathura | `include pocorc` in `zathurarc` |
| `qt5ct/colors/poco.conf`, `qt6ct/colors/poco.conf` | Qt apps | qt5ct/qt6ct with `color_scheme_path` set to it |
| `vesktop/themes/poco.theme.css` | Vesktop | turn on "poco" in Vesktop's themes |
| `zen/<profile>/chrome/poco.css` | Zen, every profile | `@import "poco.css";` in `userChrome.css` |
| `niri/poco.kdl` | niri: poco's keys, blur for poco's surfaces, the blurred copy of the wallpaper in the overview's backdrop, focus ring and border in the accent, the overview's zoom, backdrop and workspace shadow, the hot corner, the Alt+Tab switcher's highlight, preview size and keys, HMotion's animations (none unless `motion = "full"`) | `include "poco.kdl"` at the end of `config.kdl`; niri reloads it live |

It also sets dconf's `color-scheme` and the GTK 3 theme (`adw-gtk3` or `adw-gtk3-dark`), which apps follow through the settings portal. The 16 terminal colours are poco's own, made from each skin's colours; no board defines them.

## Home Manager

```nix
imports = [ inputs.poco.homeModules.default ];
programs.poco = {
  enable = true;
  settings = "/home/me/nixos/modules/desktop/poco";  # linked as ~/.config/poco, writable
  phone.enable = true;  # your iPhone through Tether: see Phone
};
```

This installs pocod, the shell and the fonts, and starts both as user services bound to `graphical-session.target`, with tetherd too when `phone.enable` is on. If the shell restarts while the screen is locked, pocod tells it to lock again.

## The palette

`poco ui surface=palette` (mod+space) opens it, centred 30 % down the screen and 880 px wide (`palette.position` and `palette.width` change both); `mode=voice` (mod+v) opens it listening, `mode=chars` (mod+;) on emoji and characters. Empty, it lists what you ran last, then every app by name. Type to search everything at once: commands, settings, open windows and apps. A prefix typed first narrows it to one provider, and ⌫ on an empty input leaves it:

| Prefix | Mode | What it lists |
|---|---|---|
| `>` | cmd | commands and settings |
| `/` | find | open windows by title or app, with the workspace each is on: ↵ goes there, ctrl+↵ closes it (files and notes later). Over niri's overview the palette opens here |
| `.` | apps | the installed apps, by name until you type |
| `!` | notif | the notification history: ↵ default action, ctrl+↵ the second, del dismisses, shift+del clears all |
| `cb ` | clip | text copied since pocod started: ↵ copies it again |
| `=` | calc | `qalc`'s answer: ↵ copies it. An expression typed without `=` gets an answer row too, and so does an amount with no operator: a number with a currency code or sign (`10usd`, `$10`) or with a unit from outside the metric system (`5ft`, `3 cups`, `70°F`). Money comes out in euros and units in metric (°C, litres, km/h) unless you name one with `to` (`10 USD to GBP`). ` in ` doesn't convert: qalc reads it as inches. |
| `;` | chars | emoji and special characters, below |
| `?` | define | one card for a word: its senses, similar and opposite words and its translations, below. ↵ copies the selected sense, Tab and ↑↓ move between senses, alt+l asks again in the next language that has the word |
| `tr ` | translate | the text translated on your LibreTranslate server, below. ↵ copies, ctrl+↵ types it into the window you came from (copies when there is none), ctrl+1 and ctrl+2 copy another wording, Tab swaps the direction, alt+←/→ change the target language, alt+l opens Settings › Region & language |
| `~` `@` `pw ` | people, agent, pw | not built yet: the palette says so |

↑↓ move, ↵ runs, ctrl+↵ runs the second action, ctrl+1–9 run the nth row. Tab on a setting (`theme`, `skin`, `motion`, `keycaps`, `peek strip`, `accent`) chooses its value; `theme dark` sets it directly. Esc steps back: the value, the query, the mode, then the palette. Closed with Esc or by running a row, the palette opens fresh the next time; left with a click outside or its own key, it opens again where you were (query, mode, selection) for 90 s, unless it opens on another mode.

Commands are found by name in mixed results too, without `>`: the surfaces (Settings, Controls, Notifications, Calendar, Player, Pair a phone, Activity, Scripts & services, Inspect, niri's Overview), the palette's own modes (Emoji & characters, Clipboard, Keeping it awake, Voice), and the Controls toggles (Wi-Fi, Bluetooth, Do not disturb, Espresso, Night light, Power), each with its state under its name. ↵ on a toggle switches it as its tile does and closes the palette.

Apps start as niri's children through its socket. Apps that run in a terminal start with `xdg-terminal-exec`. The empty palette shows what you ran recently, kept in `~/.local/state/poco/recent.json`.

The clipboard history lives in pocod's memory only, not in `~/.local/state` as the board says: copied passwords never reach the disk. Text that a password manager marks with `x-kde-passwordManagerHint` is never kept, unless `clipboard.skip_secrets` is off. `clipboard.keep = false` keeps no history and clears it; `clipboard.max` is how many items it holds, and `clipboard.expire` drops copies older than 1 hour or 24 hours (pocod checks every 10 s). `clipboard.images` also keeps copied pictures, up to 20 of them and 20 MB each, as files in `$XDG_RUNTIME_DIR` (a tmpfs) that go when the entry does; they follow the text rows in `cb`, and the preview shows the picture. `clipboard.primary = "merged"` adds what you select (the middle-click buffer) to the history; `"off"` writes dconf's `gtk-enable-primary-paste = false`, which stops middle-click paste in GTK apps only.

`palette.matching` is "exact" (what you typed, as a prefix or inside a word), "fuzzy" (also letters in order and a row's keywords) or "loose" (also every word of the query somewhere in the title or the keywords). `palette.learn = false` stops what you pick ranking higher next time. `palette.web = true` shows "Search the web for …" when nothing matches, which opens DuckDuckGo in your browser. `palette.rows` sets how many results show before the list scrolls, and `palette.preview` the preview pane on the right, which also hides on screens under 1100 px wide.

Voice, plain words, chats, agents and Bitwarden have their frontend and their ops, which answer that the backend isn't built yet.

### Define

English comes from WordNet 3.0 (`.#wordnet`, read in place): the senses of the most used part of speech first, each with its first example, similar words and, for an adjective, the antonym of itself or of its head (ephemeral: permanent). Inflected forms find their base (`ran`, `flowers`, `happier`). Other languages come from dictionaries that pocod downloads into `~/.local/share/poco/dictionaries/<name>/` for the names in `define.dictionaries`, and removes when a name leaves the list. Two sources:

- FreeDict, named as FreeDict names it (`ita-eng`), from the catalogue at freedict.org, checked against its sha512.
- WikDict, named `wikdict:fr-en` with its two-letter codes, from download.wikdict.com. Its zip has no checksum: curl's `-f` and `unzip -t` check it.

Settings › Region & language turns a language on or off, and lists a pair added by hand in `config.toml` with its size, its progress and Remove. A language's chip adds both directions with English: the FreeDict name where its build is WikDict's current one, else the WikDict name. A pair that fails shows why, with Try again.

Content that doesn't fit scrolls with the wheel or touchpad. A word is looked up in every ready dictionary and in WordNet. English answers first, then the languages in the order of the list; alt+l goes to the next. The card's senses come from the `X-eng` dictionary (its glosses, in X, where it has them: FreeDict's Italian and Spanish and WikDict's French do, Danish has none, so it shows the translation); the grid shows the first translation into each other language you have. Each language also gets its word forms, built once from kaikki.org's Wiktionary extract (CC BY-SA) into `~/.local/share/poco/dictionaries/forms-xx/forms.tsv` (sorted `form<TAB>lemma`, searched in place; Settings lists it as "Italian word forms" and removes it with the language). So `?fossi` shows essere ("form of essere, also fosso"), and `?case` shows casa. Italian and Spanish also drop attached pronouns (`calpestami`, `mangiarlo`, `cómpralo`). Non-English lookups are case-insensitive, and only English has similar and opposite words. A `?` or `tr ` in `palette.off` types as text.

### Translate

`tr ` sends the text to the LibreTranslate server in `translate.url` after 300 ms of no typing, and detects the language. Every language the server lists at `/languages` is available. The result goes to English, or to Italian for English text. alt+←/→ (or a click on the target chip) cycles the target through the targets the server offers for that source, and the choice holds until the shell restarts. Tab swaps source and target and asks again. With `url = ""` the palette says Translate needs a server, and Settings › Providers › Translate has the field for it. Nothing leaves the machine except the text, to that one address.

### Emoji and characters

`;` (mod+;) searches emoji and characters by name, in English and in each language of `characters.languages`, or by code (`U+2192`). A word shows the four best characters, then every emoji that matches; a category (Tab, shift+Tab) lists all of its own. Empty, All starts with `characters.favourites`, then what you inserted last (`~/.local/state/poco/characters.json`).

↵ closes the palette and pocod types the character into the window you were in ("into Mail" names it) with `wtype`, which needs the compositor's virtual-keyboard protocol. shift+↵ types it the same way but keeps the palette open. Presses less than 300 ms apart are typed together once they pause, so the palette keeps the keyboard through a burst and a shift+↵ never reaches the app, where it might send a message; then the palette lets go of the keyboard while pocod types, and takes it back. Held, shift+↵ repeats on niri's default timing (after 600 ms, 25 a second), since Qt sends the palette no key repeats. Characters appear in the app only after the pause: typing each one at once would hand the keyboard to the app between presses. The input-method protocol, which avoids that, isn't built. ctrl+c copies instead. Without `wtype` the character lands on the clipboard. Esc clears the query, then leaves `;`.

Each character shows its Compose sequence (◆ is the Compose key) from `~/.XCompose`, or `$XCOMPOSEFILE`, else the system table, and its `ctrl+shift+u` code. Settings › Keyboard has the board's cheat sheet of the most asked-for sequences, read from the same tables, and the switch for the tips. A tip comes once per character, ever, and only for one that has a Compose sequence: most emoji have none. Which key is Compose is niri's `xkb` option (`compose:ralt` and the like) in your `config.kdl`; Settings › Keyboard sets it.

The data is Unicode 17's emoji list and character names, CLDR's annotations, libX11's `en_US.UTF-8/Compose` and HTML's entity names, all from nixpkgs (`.#chars`). Activities, travel, objects and flags have no tab on the board: they show in All and in search. Emoji newer than your emoji font show as boxes.

## Notifications

pocod owns `org.freedesktop.Notifications`. If another server (noctalia, mako) holds the name, pocod says so on stderr and runs without notifications. The history is kept in `~/.local/state/poco/notifications.json`, newest last, 200 at most.

Toasts appear top right and never take focus. A single toast shows in full with its actions; more stack compact, newest on top, three at most. They leave after 6 s; critical ones stay. With do not disturb on, only the kinds in `notifications.through` show as toasts: critical ones, and "alarms" (a notification whose category contains `alarm`; few apps set one). `notifications.schedule` turns do not disturb on at 22:00 and off at 07:00; switching it by hand inside those hours holds until the next change. Settings › Notifications › Per app lists the apps that have notified and mutes or unmutes each.

A notification with an `inline-reply` action (KDE's extension, which Tether and chat apps use) has a reply field: clicking it gives the toast the keyboard, ↵ sends (`poco notif.reply n=12 text=…`, the app gets `NotificationReplied`), and the toast stays while you type. One with Tether's `copy-code` action shows the code big with Copy: pocod copies it, clipboard history skips it, and it's cleared from the clipboard a minute later if it's still there.

```bash
poco ui surface=toast do=open      # mod+↵: the newest toast's default action
poco ui surface=toast do=second    # mod+shift+↵: its second action
poco ui surface=toast do=dismiss   # mod+⌫
poco notif.action n=12 key=default
poco notif.dismiss n=12            # read, and gone from the toasts
poco notif.remove n=12             # gone from the history too
poco notif.read                    # all read
poco notif.clear
poco dnd.toggle                    # or dnd.set on=true
```
