# AGENTS.md

poco shell is the desktop layer that replaces noctalia on satie (niri, Asahi). The global rules apply. These are the local ones.

## The spec

The design canvas "poco: Glass & Calm" is the spec. It is claude.ai artifact `4fcb4d26-74a0-4087-8591-48d6ad3cccdb`, one board per surface (HPalette, HNotify, HControl, …). Read the board fully before building a surface: its markup gives the layout, and its `renderVals()` gives the copy, sizes, colours and states. The goal is UI perfect: same structure, copy, tokens, states and keys. Pixel-exact is not required. HTokens is the token sheet, HBackend the architecture, and Interaction-map the keys.

## Architecture (board HBackend)

- `shell/` is Quickshell QML. It draws. It never spawns a process or writes a file: no `Process`, no `FileView` writes.
- `daemon/` is pocod plus the `poco` CLI. Everything that changes something goes through pocod.
- The shell reads live state itself where Quickshell has a service for it (PipeWire, UPower, MPRIS, tray, Bluetooth, Networking, ext-workspace through `Quickshell.WindowManager`). Requests to the compositor or to an app (focus a workspace, activate a tray item) also go straight through those services; changes to the system, settings or files go through pocod.
- The two talk JSON lines over `$XDG_RUNTIME_DIR/poco.sock`. A request is `{"id","op",…}` and gets `{"id",…}` back. Events are `{"event",…}`. `ui` is forwarded to the shell as an event (`poco ui surface=palette`), which is how niri binds reach surfaces.
- niri's IPC has no Quickshell service: pocod follows its event stream and sends it on as the `niri` event (windows, workspaces, the overview, `Pocod.niri` in the shell), and `niri.action` sends one action (focus, float, move a window).
- One exception: the polkit agent is Quickshell's `PolkitAgent` in the shell, since it wraps polkit's own agent library and its helper.
- pocod is also the xdg-desktop-portal backend (`daemon/src/bin/pocod/portal.rs`): a request shows a dialog in the shell (the `portal` event) and waits for its `portal.reply`.
- With `POCO_GREETER` set, pocod serves only the login screen (`shell/greeter.qml`, run by `poco-greeter` under greetd): the look from `/var/lib/poco/greeter`, the people, the modes, restart and shut down.
- A feature whose backend isn't built yet answers its ops with `{"disabled","why"}`, from the table in `daemon/src/lib.rs`. Its frontend still exists and shows the board's disabled state.
- Restarting either side loses nothing. The shell resubscribes on reconnect.

## Shell

- `shell/Theme.qml` holds the token sheet plus the surface tokens the boards share (surface, shadow, tiles, motion). A value only one surface uses stays in that surface's file.
- `shell/kit/` holds what several surfaces draw: `Icon` (the canvas's icon set), `Battery` (the battery icon, coloured for Power saver and charging), `Key` (keycaps), `Caps` (a Compose sequence's keycaps), `Label`, `AppIcon`, `Hit` (a click area with the hand cursor, the hover tint and a darker tint while held), `Pulse` (the opacity breath of something waiting), `Ibeam` (the I-beam over a `TextInput`), `Fling` (the coasting after a touchpad scroll), `ScrollMark` (the scrollbar while it moves and the fade over the edge that has more), `DevMark`, `Inspectable` (what the mod+shift+i inspector names: a piece, its setting, the file that draws it, its data), `FocusRing` (the boards' focus ring on what the keyboard has).
- Anything clickable uses `Hit`, or sets `cursorShape: Qt.PointingHandCursor` where it draws its own hover. A text input gets an `Ibeam` child.
- Anything clickable is also a Tab stop, except a window's full screen and close buttons: `activeFocusOnTab`, Space or ↵ (Space alone on a switch or segment in a dialog, so ↵ runs its main action), and a `FocusRing`. A list whose selection shows is one stop, and a row is the stop for the controls in it. Clicks don't take focus, so the ring only follows the keyboard. A text field that writes a setting saves when it loses focus, and Esc puts it back. A surface whose board gives Tab a meaning (palette, player, capture bar, the strip's panel) keeps it.
- A Flickable or ListView stops at its bounds (`boundsBehavior: Flickable.StopAtBounds`) and gets a `Fling { view: … }` child.
- Something that waits on pocod or a service says so where its state shows: words ending in "…" in the accent, pulsing with `Pulse` (a switch or segment shows the new value at once and pulses instead), and it ignores a second press until the answer. A failure goes back to the real state and says why in `urgent`.
- Every change follows the usual desktop UX rules, where the board is silent too. Content that scrolls shows it: a scrollbar while it moves, and a cut-off last row or a fade at the edge. Content keeps its padding: no border, focus ring or text touches or is clipped by its container. Anything that loads shows a loader from the first moment. Every control answers at once: hover, press, the new value, or why it can't. A setting shows its change where it was made. A choice the system can make itself (what a server supports, what is installed) isn't a setting. Check each of these in `shot` before reporting.
- Every surface shows `DevMark` (it shows only when the shell runs from a checkout): the strip, the Controls column, the palette, Settings, the system dialogs, the inspector, the login screen, and each new one. `kit/icons.js` is generated: run `scripts/icons.py <Icon.dc.html> shell/kit/icons.js` when the canvas's Icon component changes, never edit it by hand.

## Quickshell

The pinned version is 0.3.2 (Qt 6.12). Besides the usual services it has `Quickshell.Networking`, `Services.Polkit`, `Services.Pam`, `Services.Greetd`, `Wayland._BackgroundEffect` (compositor blur through ext-background-effect, with a `blurRegion`), `Wayland._IdleNotify` (`IdleMonitor` with `respectInhibitors`) and `WindowManager`. Check what it already offers before writing code for a protocol.

## Checks

Run these from the dev shell:

- `check`: rustfmt, clippy with `-D warnings`, the tests, and a headless load of the shell. Any `WARN` or `ERROR` from Quickshell fails it.
- `shot <png> ['command' …]`: renders the shell in headless sway at satie's logical size (2048x1280), with its own D-Bus, PipeWire and pocod, after running each command (`notify-send …`, `poco …`, `wtype -s 300 -k Down …`, one `wtype` per key sequence). Set `POCO_CONFIG` to a config file to start from. Fonts are the boards' (Manrope, JetBrains Mono). sway renders on the GPU's render node, so shaders (shadows, one-colour icons) show; blur doesn't, since sway has no ext-background-effect. Compare the result with the board in both skins and both themes. `shot`'s pocod uses the real system bus, so the Controls column shows and can change this laptop: never send keys or ops that toggle Wi-Fi, Bluetooth, brightness, power or Espresso from `shot`.

## Workflow

Size every request before working on it. A list of things to do gets a size per item.

- **S**: the cause is known or a quick look finds it, and the diff is small (about 50 lines or less): a label, an icon, copy, a token, a hover fix, a missing case. No plan. Do it yourself in a worktree, or, in a list, hand it to a Sonnet or Haiku subagent with a brief of a few lines: the cause with file:line, the edit, the checks to run.
- **M**: a bug whose cause needs digging, or a feature inside one existing surface. One planning subagent on Opus at medium effort.
- **L**: a new surface, a rework across surfaces, or a new pocod op or setting. One planning subagent on Opus at high effort.

Items of a list that touch the same surface or files form a group: one planner and one implementer for the group, in one worktree named for it.

For M and L:

1. Spawn the planner with the planner brief and the item or group. It writes the plan to `.worktrees/plans/<slug>.md` and replies with the gist.
2. Michele approves the gist. Feedback goes to the same planner with SendMessage, not to a new one.
3. Spawn an implementing subagent on Sonnet (Haiku for a mechanical plan) with the implementer brief, in `.worktrees/<slug>`.
4. Run the checks, then reply with a testing guide: how to run the worktree (`dev --worktree <name>`), what to test for every part of the change, and, where the change touches the nixos config, how to test that live (a patch or a custom nix shell).
5. Refine back and forth until Michele approves, then commit and merge to main as usual.

The orchestrator of a list stays thin: every agent that finishes wakes it, and each wake re-reads its whole context. Work from the agents' short replies. Read a whole plan or diff only when a reply says something is wrong, and leave an item's work to its agent once it has one. Run at most 3 implementers at a time: each worktree builds pocod in its own cargo target, and satie has 7.6 GB of RAM. When the items are done, apply them all into one worktree and run `check` there, since the combined tree is what lands. Report per item.

### Planner brief

You plan one item, or one group of items, for poco. You don't implement and you don't change the repo or create worktrees.

- Read the code the item touches, in ranges (`grep -n`, `sed -n`) when a file is long.
- Read the board it concerns. The artifact tools save the canvas files in the session scratchpad under `artifact-files/4fcb4d26-74a0-4087-8591-48d6ad3cccdb/project/<Board>.dc.html`; read from there when they exist. Grep a board's `renderVals()` for what you need rather than reading it whole.
- A picture (a `shot`, a rendered variant): render it once, look at it once, then work from what you saw. Every image you open stays in your context for the rest of the run.
- Git as the agent user needs `git -c safe.directory='*'`, and nix needs `nix develop path:<dir>`. Scratch files go in your scratchpad under `<slug>/`.

The plan is for a Sonnet implementer. It stays under 10 kB for M and 20 kB for L, and holds:

- for a bug, the root cause with file:line evidence; for a feature, how poco works there today, in a few lines
- the exact edits: files, names in the file's idioms, tokens from `Theme.qml`, copy in the boards' voice
- corner cases, and the UX choices that keep it consistent with the rest of poco
- the docs and tests to update, and the `shot` commands to compare
- open questions, each with a recommended default (what any ordinary app does). If the item is vague, propose a scope. If it isn't poco's fault, say so with evidence and propose the smallest useful thing, maybe nothing.

Leave out what the implementer can read in the code or in this file. Keep the change as simple as the task allows.

Reply in 12 lines or less: the approach, the size (say so if it's smaller than it was sized, so it can go the S route), and the open questions with their defaults.

### Implementer brief

You implement one approved plan, `.worktrees/plans/<slug>.md`, or for an S item the brief in your prompt. Michele approved it with every open-question default.

1. Follow the plan exactly. If the code has moved or a detail is wrong, make the smallest correct deviation and report it. If the plan is wrong in a way that needs a decision, stop and report instead of redesigning.
2. Create your worktree from the repo root: `git -c safe.directory='*' worktree add .worktrees/<slug> -b <slug> main`. Work only there. Never edit the main checkout or `/home/michele/nixos`: a nixos change goes in `.worktrees/plans/<slug>.nixos.patch`, made with `diff -u` against a copy in your scratchpad.
3. Don't commit: the change is committed after Michele tests it.
4. Run `nix develop path:. -c check` from the worktree. If it fails on permissions (`.direnv`, target locks), use `GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*' nix develop git+file://$PWD -c check`. Keep the worktree's own cargo target: a target shared between worktrees makes `shot` run another branch's pocod. `check` passes with no WARN or ERROR. Run the plan's `shot` commands and look at each picture once.
5. Write Michele's testing guide to `.worktrees/plans/<slug>.test.md`: how to run it (`nix develop path:.worktrees/<slug> -c dev --worktree <slug>`, from the repo root), and what to try for every part, with the expected result.
6. Reply in 12 lines or less: files changed, the `check` result (with the failing output if it fails), what `shot` showed, what you couldn't verify, any deviation.

## Git

Work in a worktree under `.worktrees/` (ignored).

## Versions

poco follows Semantic Versioning. The version lives in `daemon/Cargo.toml` alone: `flake.nix` reads it from there, and pocod's `version` op (shown in Settings) is built from it. Each release is a tag `vX.Y.Z` on main.

A release happens only when the user asks for one, after several fixes and features have landed; an approved change merges without a bump, and nobody asks about releasing it. The release is one commit on main, `chore(release): X.Y.Z`, that bumps `daemon/Cargo.toml` and `daemon/Cargo.lock`, and that commit gets the tag. The bump follows the commits since the last tag:

- a breaking change (`!`) or a `feat`: the minor version while poco is 0.x
- a `fix` or `perf` and nothing bigger: the patch version
- only `docs`, `refactor`, `test`, `build`, `ci`, `style` or `chore`: no release

Breaking means something the user's setup relies on changes: a `config.toml` or `poco.kdl` key, a socket op or event, a `poco` command, a home-manager option, a niri bind. A release whose bump also requires nixos config changes updates `/home/michele/nixos` in the same round.
