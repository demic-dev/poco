# poco shell

A keyboard-first shell for niri, on Wayland. "poco a poco": little by little.

It is two processes:

- `poco-shell` draws every surface. It is a Quickshell config in `shell/`.
- `pocod` owns the config and does everything that changes the system. It is in `daemon/`, with the `poco` CLI.

At the moment poco draws the wallpaper ("blooms", the desk on every board) and themes it from the config.

## Run

Enter the dev shell with `nix develop` or direnv, then:

```bash
dev      # pocod and the shell from this checkout; the shell reloads on save
check    # format, lint, test, and load the shell headless
shot desk.png 'config.set key=appearance.theme value=dark'
```

The packages are `.#pocod` (both binaries) and `.#poco-shell` (Quickshell with this config).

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
poco show surface=palette                         # forwarded to the shell
```
