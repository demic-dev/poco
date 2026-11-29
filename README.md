# poco shell

A keyboard-first shell for niri, on Wayland. "poco a poco": little by little.

It is two processes:

- `poco-shell` draws every surface. It is a Quickshell config in `shell/`.
- `pocod` owns the config, is the notification server and does everything that changes the system. It is in `daemon/`, with the `poco` CLI.

At the moment poco draws the wallpaper ("blooms", the desk on every board) and the toasts, both themed from the config.

## Run

Enter the dev shell with `nix develop` or direnv, then:

```bash
dev      # pocod and the shell from this checkout; the shell reloads on save
check    # format, lint, test, and load the shell headless
shot toast.png 'notify-send hello' 'poco config.set key=appearance.theme value=dark'
```

`shot` runs each argument as a command in a headless session (its own sway, D-Bus and pocod, with `poco` on `PATH`), then saves a screenshot. `POCO_CONFIG=<file>` starts it from that config.

The packages are `.#pocod` (both binaries), `.#poco-shell` (Quickshell with this config) and `.#manrope`, the interface font, which nixpkgs no longer ships.

## Config

`~/.config/poco/config.toml`. Every key has a default, so an empty or missing file works.

```toml
[appearance]
skin = "calm"      # "calm" or "glass"
theme = "auto"     # "dark", "light" or "auto": light from 07:00 to 19:30
accent = ""        # "#RRGGBB", or "" for the skin's own
motion = "full"    # "full", "reduced" or "off"
wallpaper = ""     # a path, or "" for blooms
```

pocod watches the file and applies a change at once. A file with any bad value is not applied: pocod keeps the last good config and logs each problem on stderr.

## The poco CLI

`poco <op> [key=value ...]` sends one request to pocod. A value is read as JSON if it parses, else as a string. It prints nothing on success, prints the reply when it carries data, and on failure prints to stderr and exits 1.

```bash
poco config.get
poco config.set key=appearance.skin value=glass   # rewrites the file, keeping comments
poco ui surface=toast do=dismiss                  # forwarded to the shell
```

## Notifications

pocod owns `org.freedesktop.Notifications`. If another server (noctalia, mako) holds the name, pocod says so on stderr and runs without notifications. The history is kept in `~/.local/state/poco/notifications.json`, newest last, 200 at most.

Toasts appear top right and never take focus. A single toast shows in full with its actions; more stack compact, newest on top, three at most. They leave after 6 s; critical ones stay. With do not disturb on, only critical ones show as toasts.

```bash
poco ui surface=toast do=open      # mod+↵: the newest toast's default action
poco ui surface=toast do=second    # mod+shift+↵: its second action
poco ui surface=toast do=dismiss   # mod+⌫
poco notif.action n=12 key=default
poco notif.dismiss n=12            # read, and gone from the toasts
poco notif.remove n=12             # gone from the history too
poco notif.clear
poco dnd.toggle                    # or dnd.set on=true
```
