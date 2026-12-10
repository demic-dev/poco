//! Themes for other apps, rendered from the active skin, theme and accent: GTK, Ghostty,
//! zathura, Qt, Vesktop, Zen and niri's own file. The colours are the boards' (HTokens
//! and the sheet and panel colours on every board); the 16 terminal colours are poco's own,
//! since no board defines them.

pub struct Palette {
    pub dark: bool,
    /// The page behind everything, and an opaque panel on it.
    pub sheet: &'static str,
    pub surface: &'static str,
    pub fg: &'static str,
    pub muted: &'static str,
    pub faint: &'static str,
    pub line: &'static str,
    pub accent: String,
    pub on_accent: &'static str,
    pub urgent: &'static str,
    pub ok: &'static str,
    pub warn: &'static str,
    pub ansi: [&'static str; 16],
}

/// "auto" is light from 07:00 to 19:30, as Settings › Appearance says.
pub fn is_dark(theme: &str, minute_of_day: u32) -> bool {
    match theme {
        "dark" => true,
        "light" => false,
        _ => !(7 * 60..19 * 60 + 30).contains(&minute_of_day),
    }
}

pub fn palette(skin: &str, dark: bool, accent: &str) -> Palette {
    let glass = skin == "glass";
    let mut p = match (glass, dark) {
        (false, true) => Palette {
            dark,
            sheet: "#16171A",
            surface: "#26282D",
            fg: "#E9EAEC",
            muted: "#A9ADB4",
            faint: "#8E929A",
            line: "#2E3035",
            accent: "#AEB9CF".into(),
            on_accent: "",
            urgent: "#F0A59B",
            ok: "#A8CBB0",
            warn: "#E3C38E",
            ansi: [
                "#2A2C31", "#F0A59B", "#A8CBB0", "#E3C38E", "#AEB9CF", "#C9B3D6", "#A7C9C9",
                "#C8CBD1", "#5A5E66", "#F5BDB5", "#BEDAC4", "#EDD3A8", "#C6CEDD", "#DACAE3",
                "#BFDADA", "#E9EAEC",
            ],
        },
        (false, false) => Palette {
            dark,
            sheet: "#F2F2F3",
            surface: "#FAFAFB",
            fg: "#1F2125",
            muted: "#50545C",
            faint: "#62666E",
            line: "#DCDDE0",
            accent: "#5A6680".into(),
            on_accent: "",
            urgent: "#B0463C",
            ok: "#3F7A55",
            warn: "#8A5A12",
            ansi: [
                "#3A3D44", "#B0463C", "#3F7A55", "#8A5A12", "#5A6680", "#7A5A8C", "#3D7676",
                "#D5D7DB", "#62666E", "#C25A50", "#4E8E66", "#A06C1A", "#6E7B96", "#8E6EA0",
                "#4E8A8A", "#F2F2F3",
            ],
        },
        (true, true) => Palette {
            dark,
            sheet: "#0F1115",
            surface: "#1E212B",
            fg: "#F2F3F7",
            muted: "#B4B8C4",
            faint: "#9095A3",
            line: "#2B2F3A",
            accent: "#9DB4FF".into(),
            on_accent: "",
            urgent: "#FF9C8F",
            ok: "#8FD6A0",
            warn: "#F2C27B",
            ansi: [
                "#262A36", "#FF9C8F", "#8FD6A0", "#F2C27B", "#9DB4FF", "#D4A5FF", "#8FD6E0",
                "#C9CCD6", "#5C6273", "#FFB8AE", "#AAE5B8", "#F7D49E", "#BCCBFF", "#E2C2FF",
                "#AEE4EC", "#F2F3F7",
            ],
        },
        (true, false) => Palette {
            dark,
            sheet: "#F4F5F8",
            surface: "#FFFFFF",
            fg: "#14161C",
            muted: "#4A4F5C",
            faint: "#5F6472",
            line: "#DCDFE6",
            accent: "#3655D4".into(),
            on_accent: "",
            urgent: "#C0352B",
            ok: "#2E7D4F",
            warn: "#9A5B00",
            ansi: [
                "#2A2E3A", "#C0352B", "#2E7D4F", "#9A5B00", "#3655D4", "#8A3FC0", "#1F7A86",
                "#9095A3", "#5F6472", "#D24A40", "#3A9462", "#B06E0F", "#4B6AE6", "#A055D6",
                "#2A909E", "#DCE1EA",
            ],
        },
    };
    if !accent.is_empty() {
        p.accent = accent.to_string();
    }
    p.on_accent = if luminance(&p.accent) > 0.55 {
        "#0F1115"
    } else {
        "#FFFFFF"
    };
    p
}

/// Relative luminance of `#RRGGBB`, 0 to 1, as the boards compute it for text on the accent.
fn luminance(hex: &str) -> f64 {
    let [r, g, b] = rgb(hex);
    (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0
}

fn rgb(hex: &str) -> [f64; 3] {
    let n = u32::from_str_radix(hex.trim_start_matches('#'), 16).unwrap_or(0);
    [
        f64::from((n >> 16) & 255),
        f64::from((n >> 8) & 255),
        f64::from(n & 255),
    ]
}

/// `#RRGGBB` at opacity `a` over `under`, for apps that take no alpha.
fn mix(hex: &str, under: &str, a: f64) -> String {
    let (top, bottom) = (rgb(hex), rgb(under));
    let c = |i: usize| (top[i] * a + bottom[i] * (1.0 - a)).round() as u8;
    format!("#{:02X}{:02X}{:02X}", c(0), c(1), c(2))
}

/// `rgba(r, g, b, a)`, for apps that take CSS colours.
fn rgba(hex: &str, a: f64) -> String {
    let [r, g, b] = rgb(hex);
    format!("rgba({r}, {g}, {b}, {a})")
}

/// GTK's colours, plus its menus dressed as poco's (board HMenus): GTK 4's popover menus,
/// or GTK 3's menus, which cascade.
pub fn gtk(p: &Palette, skin: &str, version: u8) -> String {
    let glass = skin == "glass";
    let shadow = match (glass, p.dark) {
        (false, true) => "0 12px 40px rgba(0,0,0,.28)",
        (false, false) => "0 10px 36px rgba(30,34,44,.10)",
        (true, true) => "0 20px 50px rgba(0,0,0,.45)",
        (true, false) => "0 20px 50px rgba(30,40,80,.18)",
    };
    let hover = match (glass, p.dark) {
        (false, true) => "rgba(255,255,255,.09)".to_string(),
        (false, false) => "rgba(20,22,28,.07)".to_string(),
        (true, dark) => format!("alpha({}, {})", p.accent, if dark { 0.22 } else { 0.14 }),
    };
    let menus = if version == 4 {
        format!(
            "\n@define-color poco_surface alpha({s}, {sa});\n@define-color poco_hover {hover};\n@define-color poco_ring alpha({a}, {ra});\n\n\
popover.menu > contents {{\n  padding: 6px;\n  border-radius: 16px;\n  background: @poco_surface;\n  box-shadow: {shadow};\n}}\n\
popover.menu modelbutton {{\n  min-height: 32px;\n  padding: 0 10px;\n  border-radius: 9px;\n}}\n\
popover.menu modelbutton:hover {{ background: @poco_hover; }}\n\
popover.menu modelbutton:focus-visible {{\n  box-shadow: inset 0 0 0 1.5px @poco_ring;\n}}\n\
popover.menu .circular-buttons button,\npopover.menu .inline-buttons button {{\n  border-radius: 9px;\n  min-height: 34px;\n}}\n\
popover.menu accelerator {{ color: {faint}; font-size: 11px; }}\n\
popover.menu separator {{ margin: 4px 8px; }}\n",
            s = p.surface,
            sa = if glass { 0.95 } else { 0.97 },
            a = p.accent,
            ra = if glass { 0.7 } else { 0.6 },
            faint = p.faint,
        )
    } else {
        format!(
            "\nmenu, .menu, .context-menu {{\n  padding: 5px;\n  border-radius: 12px;\n  background: alpha({s}, {sa});\n  border: 1px solid {line};\n}}\n\
menu menuitem {{\n  min-height: 28px;\n  padding: 0 10px;\n  border-radius: 7px;\n}}\n\
menu menuitem:hover {{\n  background: {hover};\n  color: inherit;\n}}\n\
menu menuitem accelerator {{ color: {faint}; }}\n\
menu menuitem arrow {{ -gtk-icon-source: -gtk-icontheme(\"go-next-symbolic\"); }}\n\
menu separator {{ margin: 4px 8px; }}\n\
.csd.popup decoration {{ border-radius: 12px; }}\n",
            s = p.surface,
            sa = if glass { 0.95 } else { 0.97 },
            line = p.line,
            faint = p.faint,
        )
    };
    let colours = format!(
        "/* Written by pocod from the poco skin; changes here are replaced. */\n\
@define-color accent_color {a};\n@define-color accent_bg_color {a};\n@define-color accent_fg_color {oa};\n\
@define-color destructive_bg_color {u};\n@define-color destructive_fg_color {sheet};\n\
@define-color error_bg_color {u};\n@define-color error_fg_color {sheet};\n\
@define-color success_bg_color {ok};\n@define-color warning_bg_color {w};\n\
@define-color window_bg_color {sheet};\n@define-color window_fg_color {fg};\n\
@define-color view_bg_color {sheet};\n@define-color view_fg_color {fg};\n\
@define-color headerbar_bg_color {s};\n@define-color headerbar_fg_color {fg};\n@define-color headerbar_backdrop_color @window_bg_color;\n\
@define-color popover_bg_color {s};\n@define-color popover_fg_color {fg};\n\
@define-color card_bg_color {s};\n@define-color card_fg_color {fg};\n\
@define-color dialog_bg_color {s};\n@define-color dialog_fg_color {fg};\n\
@define-color sidebar_bg_color {s};\n@define-color sidebar_fg_color {fg};\n\
@define-color borders {line};\n",
        a = p.accent,
        oa = p.on_accent,
        u = p.urgent,
        ok = p.ok,
        w = p.warn,
        sheet = p.sheet,
        s = p.surface,
        fg = p.fg,
        line = p.line,
    );
    colours + &menus
}

pub fn ghostty(p: &Palette) -> String {
    let mut out =
        String::from("# Written by pocod from the poco skin; changes here are replaced.\n");
    for (i, c) in p.ansi.iter().enumerate() {
        out += &format!("palette = {i}={c}\n");
    }
    out += &format!(
        "background = {}\nforeground = {}\ncursor-color = {}\ncursor-text = {}\nselection-background = {}\nselection-foreground = {}\n",
        p.sheet,
        p.fg,
        p.accent,
        p.on_accent,
        mix(&p.accent, p.sheet, 0.35),
        p.fg
    );
    out
}

pub fn zathura(p: &Palette) -> String {
    format!(
        "# Written by pocod from the poco skin; changes here are replaced.\n\
set default-bg \"{sheet}\"\nset default-fg \"{fg}\"\nset statusbar-bg \"{s}\"\nset statusbar-fg \"{fg}\"\n\
set inputbar-bg \"{s}\"\nset inputbar-fg \"{fg}\"\nset notification-bg \"{s}\"\nset notification-fg \"{fg}\"\n\
set notification-error-bg \"{s}\"\nset notification-error-fg \"{u}\"\nset notification-warning-bg \"{s}\"\nset notification-warning-fg \"{w}\"\n\
set highlight-color \"{hl}\"\nset highlight-active-color \"{a}\"\nset completion-bg \"{s}\"\nset completion-fg \"{fg}\"\n\
set completion-highlight-bg \"{a}\"\nset completion-highlight-fg \"{oa}\"\nset index-bg \"{sheet}\"\nset index-fg \"{fg}\"\n\
set index-active-bg \"{a}\"\nset index-active-fg \"{oa}\"\nset recolor-lightcolor \"{sheet}\"\nset recolor-darkcolor \"{fg}\"\n",
        sheet = p.sheet,
        s = p.surface,
        fg = p.fg,
        a = p.accent,
        oa = p.on_accent,
        u = p.urgent,
        w = p.warn,
        hl = rgba(&p.accent, 0.4),
    )
}

/// qt5ct/qt6ct colours, in QPalette's order: windowText, button, light, midlight, dark, mid,
/// text, brightText, buttonText, base, window, shadow, highlight, highlightedText, link,
/// linkVisited, alternateBase, noRole, toolTipBase, toolTipText, placeholderText, accent.
pub fn qtct(p: &Palette) -> String {
    let colors = [
        p.fg,
        p.surface,
        p.surface,
        p.surface,
        p.sheet,
        p.line,
        p.fg,
        p.fg,
        p.fg,
        p.sheet,
        p.sheet,
        "#000000",
        &p.accent,
        p.on_accent,
        &p.accent,
        &p.accent,
        p.surface,
        p.surface,
        p.surface,
        p.fg,
        p.faint,
        &p.accent,
    ]
    .join(", ");
    format!(
        "[ColorScheme]\nactive_colors={colors}\ndisabled_colors={colors}\ninactive_colors={colors}\n"
    )
}

pub fn vesktop(p: &Palette) -> String {
    format!(
        "/**\n * @name poco\n * @description Written by pocod from the poco skin; changes here are replaced.\n */\n\
.theme-dark, .theme-light, :root {{\n  --background-primary: {sheet};\n  --background-secondary: {s};\n  --background-secondary-alt: {s};\n  --background-tertiary: {sheet};\n  --background-floating: {s};\n  --background-base-lowest: {sheet};\n  --background-base-lower: {sheet};\n  --background-base-low: {s};\n  --background-surface-high: {s};\n  --text-normal: {fg};\n  --text-default: {fg};\n  --text-muted: {m};\n  --header-primary: {fg};\n  --header-secondary: {m};\n  --interactive-normal: {m};\n  --interactive-active: {fg};\n  --brand-experiment: {a};\n  --brand-500: {a};\n  --border-subtle: {line};\n}}\n",
        sheet = p.sheet,
        s = p.surface,
        fg = p.fg,
        m = p.muted,
        a = p.accent,
        line = p.line,
    )
}

pub fn zen(p: &Palette) -> String {
    format!(
        "/* Written by pocod from the poco skin; changes here are replaced. */\n\
:root {{\n  --zen-primary-color: {a} !important;\n  --zen-colors-primary: {s} !important;\n  --zen-colors-secondary: {s} !important;\n  --zen-colors-tertiary: {sheet} !important;\n  --zen-colors-border: {line} !important;\n  --zen-main-browser-background: {sheet} !important;\n  --toolbar-bgcolor: {s} !important;\n  --toolbar-color: {fg} !important;\n}}\n",
        a = p.accent,
        s = p.surface,
        sheet = p.sheet,
        line = p.line,
        fg = p.fg,
    )
}

/// What poco.kdl takes from config.toml besides the palette.
pub struct NiriOptions<'a> {
    pub skin: &'a str,
    pub motion: &'a str,
    /// The top-left corner opens the overview.
    pub hot_corner: bool,
    /// Which modifier opens the Alt+Tab switcher: "alt" (niri's own binds, Alt and Mod),
    /// "mod" (Mod only, so apps get Alt+Tab) or "off".
    pub switcher: &'a str,
    /// The pointer's size in pixels; niri hides it while typing, and after this many seconds
    /// still (0 for never).
    pub pointer_size: u64,
    pub hide_typing: bool,
    pub hide_still: u64,
}

/// The pointer's fill, outline and shadow opacity (board HCursor's styles): the skin's own,
/// inverted, or the user's two colours.
pub fn pointer<'a>(
    skin: &str,
    style: &str,
    fill: &'a str,
    outline: &'a str,
) -> (&'a str, &'a str, &'static str) {
    match (style, skin) {
        ("custom", _) => (fill, outline, "0.3"),
        ("inverted", _) => ("#FFFFFF", "#0B0C0F", "0.3"),
        (_, "glass") => ("#0B0C0F", "#FFFFFF", "0.35"),
        _ => ("#1E1F23", "#F6F5F1", "0.25"),
    }
}

/// niri's poco.kdl: poco's keys, the blur its surfaces ask for, the focus ring in the
/// accent, the overview and the Alt+Tab switcher (HWindows) and HMotion's animations (none
/// with reduced motion).
pub fn niri(p: &Palette, o: &NiriOptions) -> String {
    let (skin, motion) = (o.skin, o.motion);
    // HWindows' backdrop, seen where the wallpaper's blurred copy doesn't reach.
    let backdrop = match (skin == "glass", p.dark) {
        (false, true) => "#111214",
        (false, false) => "#D6D8DC",
        (true, true) => "#0C0E13",
        (true, false) => "#C9D1E0",
    };
    let hot_corners = if o.hot_corner {
        ""
    } else {
        "gestures {\n    hot-corners {\n        off\n    }\n}\n\n"
    };
    // A binds block replaces all of niri's own switcher binds, so "mod" lists Mod's again.
    let switcher = match o.switcher {
        "off" => "recent-windows {\n    off\n}\n".to_string(),
        _ => format!(
            "// niri's own binds open the switcher unless a binds block below replaces them. With\n\
// max-scale 1 the height limit wins for almost every window, so the previews share one height.\n\
recent-windows {{\n    open-delay-ms 150\n    highlight {{\n        active-color \"{a}{active}\"\n        urgent-color \"{u}73\"\n        padding 12\n        corner-radius 16\n    }}\n    previews {{\n        max-height 240\n        max-scale 1.0\n    }}\n{binds}}}\n",
            a = p.accent,
            u = p.urgent,
            // The accent at 45% on calm, 60% on glass (stronger than HWindows' 25% and 40%, as the
            // user asked); urgent at 45%.
            active = if skin == "glass" { "99" } else { "73" },
            binds = if o.switcher == "mod" {
                "    binds {\n        Mod+Tab { next-window; }\n        Mod+Shift+Tab { previous-window; }\n        Mod+grave { next-window filter=\"app-id\"; }\n        Mod+Shift+grave { previous-window filter=\"app-id\"; }\n    }\n"
            } else {
                ""
            },
        ),
    };
    let animations = if motion == "full" {
        "animations {\n    window-open { duration-ms 160; curve \"ease-out-expo\"; }\n    window-close { duration-ms 100; curve \"ease-out-quad\"; }\n    workspace-switch { spring damping-ratio=1.0 stiffness=800 epsilon=0.0001; }\n    horizontal-view-movement { spring damping-ratio=1.0 stiffness=800 epsilon=0.0001; }\n    window-movement { spring damping-ratio=1.0 stiffness=800 epsilon=0.0001; }\n    overview-open-close { spring damping-ratio=1.0 stiffness=800 epsilon=0.0001; }\n}\n"
    } else {
        "animations {\n    off\n}\n"
    };
    let mut cursor = format!(
        "cursor {{\n    xcursor-theme \"poco\"\n    xcursor-size {}\n",
        o.pointer_size
    );
    if o.hide_typing {
        cursor.push_str("    hide-when-typing\n");
    }
    if o.hide_still > 0 {
        cursor.push_str(&format!(
            "    hide-after-inactive-ms {}\n",
            o.hide_still * 1000
        ));
    }
    cursor.push_str("}\n\n");
    format!(
        "// Written by pocod from ~/.config/poco/config.toml; changes here are replaced.\n\n\
{cursor}\
layout {{\n    focus-ring {{\n        active-color \"{a}\"\n        inactive-color \"{line}\"\n        urgent-color \"{u}\"\n    }}\n    border {{\n        active-color \"{a}\"\n        inactive-color \"{line}\"\n        urgent-color \"{u}\"\n    }}\n}}\n\n\
{animations}\n\
overview {{\n    zoom 0.5\n    backdrop-color \"{backdrop}\"\n    workspace-shadow {{\n        softness 40\n        spread 10\n        offset x=0 y=10\n        color \"#00000050\"\n    }}\n}}\n\n\
{hot_corners}{switcher}\n\
// poco's surfaces ask for blur over ext-background-effect: blur what is really behind them,\n\
// frosted with grain and the skin's saturation (HTokens).\n\
layer-rule {{\n    match namespace=\"^poco-(strip|toast|osd|palette|player|session|auth|capture|pair|recording)$\"\n    background-effect {{\n        xray false\n        noise 0.04\n        saturation {saturation}\n    }}\n}}\n\n\
// niri applies a layer's grain and saturation to the background of its whole surface; only blur\n\
// follows the region asked for. poco-tone is a clear surface over the windows that gives the whole\n\
// screen the skin's saturation; the strip above it adds none, so the screen looks the same whether\n\
// the strip is hidden, peeking or open.\n\
layer-rule {{\n    match namespace=\"^poco-tone$\"\n    background-effect {{\n        xray false\n        noise 0.04\n        saturation {saturation}\n    }}\n}}\n\n\
layer-rule {{\n    match namespace=\"^poco-strip$\"\n    background-effect {{\n        noise 0.0\n        saturation 1.0\n    }}\n}}\n\n\
layer-rule {{\n    match namespace=\"^poco-backdrop$\"\n    place-within-backdrop true\n}}\n\n\
window-rule {{\n    match app-id=\"^org\\\\.quickshell$\" title=\"^Settings$\"\n    open-floating true\n    geometry-corner-radius 16\n    clip-to-geometry true\n    draw-border-with-background false\n}}\n\n\
binds {{\n    Mod+Space {{ spawn \"poco\" \"ui\" \"surface=palette\"; }}\n    Mod+V {{ spawn \"poco\" \"ui\" \"surface=palette\" \"mode=voice\"; }}\n    Mod+Semicolon {{ spawn \"poco\" \"ui\" \"surface=palette\" \"mode=chars\"; }}\n    Mod+B {{ spawn \"poco\" \"ui\" \"surface=peek\"; }}\n    Mod+N {{ spawn \"poco\" \"ui\" \"surface=panel\" \"column=notifications\"; }}\n    Mod+C {{ spawn \"poco\" \"ui\" \"surface=panel\" \"column=controls\"; }}\n    Mod+Period {{ spawn \"poco\" \"ui\" \"surface=player\"; }}\n    Mod+Escape {{ spawn \"poco\" \"ui\" \"surface=session\"; }}\n    Mod+M {{ spawn \"poco\" \"ui\" \"surface=menu\" \"of=window\"; }}\n    Mod+Shift+Space {{ switch-layout \"next\"; }}\n    XF86PowerOff allow-when-locked=true {{ spawn \"poco\" \"power.button\"; }}\n    Mod+Shift+I {{ spawn \"poco\" \"ui\" \"surface=inspect\"; }}\n    Ctrl+Shift+Escape {{ spawn \"poco\" \"ui\" \"surface=palette\" \"mode=activity\"; }}\n    Mod+L allow-when-locked=true {{ spawn \"poco\" \"session.lock\"; }}\n    Mod+D {{ spawn \"poco\" \"dnd.toggle\"; }}\n    Mod+Z {{ spawn \"poco\" \"undo\"; }}\n    Mod+Shift+Z {{ spawn \"poco\" \"redo\"; }}\n    Mod+Return {{ spawn \"poco\" \"ui\" \"surface=toast\" \"do=open\"; }}\n    Mod+Shift+Return {{ spawn \"poco\" \"ui\" \"surface=toast\" \"do=second\"; }}\n    Mod+BackSpace {{ spawn \"poco\" \"ui\" \"surface=toast\" \"do=dismiss\"; }}\n    Print {{ spawn \"poco\" \"ui\" \"surface=capture\"; }}\n    Shift+Print {{ spawn \"poco\" \"ui\" \"surface=capture\" \"now=region\"; }}\n    Alt+Print {{ spawn \"poco\" \"ui\" \"surface=capture\" \"now=window\"; }}\n    Mod+Shift+S {{ spawn \"poco\" \"ui\" \"surface=capture\" \"now=region\"; }}\n    Mod+Shift+R {{ spawn \"poco\" \"capture.toggle\"; }}\n    Mod+Shift+P {{ spawn \"poco\" \"capture.pause\"; }}\n    Mod+Shift+C {{ spawn \"poco\" \"ui\" \"surface=toast\" \"do=copy\"; }}\n{chats}\n    XF86AudioRaiseVolume allow-when-locked=true {{ spawn \"poco\" \"volume.step\" \"by=5\"; }}\n    XF86AudioLowerVolume allow-when-locked=true {{ spawn \"poco\" \"volume.step\" \"by=-5\"; }}\n    XF86AudioMute allow-when-locked=true {{ spawn \"poco\" \"volume.mute\"; }}\n    Mod+XF86AudioRaiseVolume allow-when-locked=true {{ spawn \"poco\" \"volume.step\" \"by=5\" \"input=true\"; }}\n    Mod+XF86AudioLowerVolume allow-when-locked=true {{ spawn \"poco\" \"volume.step\" \"by=-5\" \"input=true\"; }}\n    Mod+XF86AudioMute repeat=false allow-when-locked=true {{ spawn \"poco\" \"volume.mute\" \"input=true\"; }}\n    XF86MonBrightnessUp allow-when-locked=true {{ spawn \"poco\" \"brightness.step\" \"by=5\"; }}\n    XF86MonBrightnessDown allow-when-locked=true {{ spawn \"poco\" \"brightness.step\" \"by=-5\"; }}\n    Mod+XF86MonBrightnessUp allow-when-locked=true {{ spawn \"poco\" \"kbd.step\" \"by=10\"; }}\n    Mod+XF86MonBrightnessDown allow-when-locked=true {{ spawn \"poco\" \"kbd.step\" \"by=-10\"; }}\n    XF86AudioNext allow-when-locked=true {{ spawn \"poco\" \"ui\" \"surface=media\" \"do=next\"; }}\n    XF86AudioPrev allow-when-locked=true {{ spawn \"poco\" \"ui\" \"surface=media\" \"do=prev\"; }}\n    XF86AudioPlay allow-when-locked=true {{ spawn \"poco\" \"ui\" \"surface=media\" \"do=toggle\"; }}\n    XF86AudioPause allow-when-locked=true {{ spawn \"poco\" \"ui\" \"surface=media\" \"do=toggle\"; }}\n}}\n\nswitch-events {{\n    lid-close {{ spawn \"poco\" \"lid.close\"; }}\n}}\n",
        a = p.accent,
        line = p.line,
        u = p.urgent,
        cursor = cursor,
        animations = animations,
        backdrop = backdrop,
        hot_corners = hot_corners,
        switcher = switcher,
        saturation = if skin == "glass" { "1.5" } else { "1.1" },
        // Pinned chats open the palette's chats, which aren't built yet.
        chats = (1..=9)
            .map(|n| format!(
                "    Mod+Alt+{n} {{ spawn \"poco\" \"ui\" \"surface=palette\" \"mode=people\"; }}"
            ))
            .collect::<Vec<_>>()
            .join("\n"),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn opts<'a>(skin: &'a str, motion: &'a str) -> NiriOptions<'a> {
        NiriOptions {
            skin,
            motion,
            hot_corner: true,
            switcher: "alt",
            pointer_size: 24,
            hide_typing: true,
            hide_still: 1,
        }
    }

    #[test]
    fn the_pointer_block_names_poco_s_theme_and_its_hiding() {
        let p = palette("calm", true, "");
        let kdl = niri(&p, &opts("calm", "full"));
        assert!(kdl.contains("cursor {\n    xcursor-theme \"poco\"\n    xcursor-size 24\n    hide-when-typing\n    hide-after-inactive-ms 1000\n}"));
        let never = niri(
            &p,
            &NiriOptions {
                hide_typing: false,
                hide_still: 0,
                ..opts("calm", "full")
            },
        );
        assert!(never.contains("xcursor-size 24\n}"));
    }

    #[test]
    fn the_pointer_follows_the_skin_unless_inverted_or_custom() {
        assert_eq!(pointer("glass", "skin", "#F2D04A", "#0B0C0F").0, "#0B0C0F");
        assert_eq!(
            pointer("calm", "inverted", "#F2D04A", "#0B0C0F").0,
            "#FFFFFF"
        );
        assert_eq!(
            pointer("calm", "custom", "#F2D04A", "#0B0C0F"),
            ("#F2D04A", "#0B0C0F", "0.3")
        );
    }

    #[test]
    fn the_switcher_on_mod_frees_alt_tab() {
        let p = palette("calm", true, "");
        let kdl = niri(
            &p,
            &NiriOptions {
                switcher: "mod",
                ..opts("calm", "full")
            },
        );
        assert!(kdl.contains("Mod+Tab { next-window; }"));
        assert!(!kdl.contains("Alt+Tab"));
        assert!(!niri(&p, &opts("calm", "full")).contains("binds {\n        Mod+Tab"));
        let off = niri(
            &p,
            &NiriOptions {
                switcher: "off",
                ..opts("calm", "full")
            },
        );
        assert!(off.contains("recent-windows {\n    off\n}"));
    }

    #[test]
    fn the_layout_switch_power_button_and_lid_are_bound() {
        let kdl = niri(&palette("calm", true, ""), &opts("calm", "full"));
        assert!(kdl.contains("Mod+Shift+Space { switch-layout \"next\"; }"));
        assert!(
            kdl.contains(
                "XF86PowerOff allow-when-locked=true { spawn \"poco\" \"power.button\"; }"
            )
        );
        assert!(kdl.contains("switch-events {\n    lid-close { spawn \"poco\" \"lid.close\"; }"));
    }

    #[test]
    fn the_hot_corner_can_be_turned_off() {
        let p = palette("calm", true, "");
        assert!(!niri(&p, &opts("calm", "full")).contains("hot-corners"));
        let kdl = niri(
            &p,
            &NiriOptions {
                hot_corner: false,
                ..opts("calm", "full")
            },
        );
        assert!(kdl.contains("hot-corners {\n        off\n    }"));
    }

    #[test]
    fn auto_is_light_from_seven_to_half_past_seven() {
        assert!(is_dark("auto", 6 * 60 + 59));
        assert!(!is_dark("auto", 7 * 60));
        assert!(!is_dark("auto", 19 * 60 + 29));
        assert!(is_dark("auto", 19 * 60 + 30));
        assert!(!is_dark("light", 23 * 60));
    }

    #[test]
    fn a_custom_accent_picks_readable_text_on_it() {
        assert_eq!(palette("glass", true, "#FFFFFF").on_accent, "#0F1115");
        assert_eq!(palette("glass", true, "#000000").on_accent, "#FFFFFF");
        assert_eq!(palette("calm", false, "").accent, "#5A6680");
    }

    #[test]
    fn reduced_motion_turns_niri_animations_off() {
        let p = palette("calm", true, "");
        assert!(niri(&p, &opts("calm", "reduced")).contains("animations {\n    off\n}"));
        assert!(niri(&p, &opts("calm", "full")).contains("window-open { duration-ms 160;"));
    }

    #[test]
    fn mixing_without_alpha_lands_between_the_two() {
        assert_eq!(mix("#FFFFFF", "#000000", 0.5), "#808080");
    }

    #[test]
    fn niri_rules_escape_the_dot_in_kdl() {
        let kdl = niri(&palette("calm", true, ""), &opts("calm", "full"));
        assert!(kdl.contains(r#"app-id="^org\\.quickshell$""#));
    }

    #[test]
    fn the_screen_takes_the_saturation_once_whether_the_strip_shows_or_not() {
        let kdl = niri(&palette("glass", true, ""), &opts("glass", "full"));
        assert!(kdl.contains("match namespace=\"^poco-tone$\"\n    background-effect {\n        xray false\n        noise 0.04\n        saturation 1.5"));
        let strip = kdl
            .find("match namespace=\"^poco-strip$\"")
            .expect("a rule of the strip's own");
        assert!(strip > kdl.find("^poco-(strip|").expect("the shared rule"));
        assert!(kdl[strip..].starts_with("match namespace=\"^poco-strip$\"\n    background-effect {\n        noise 0.0\n        saturation 1.0"));
    }

    #[test]
    fn only_the_blurred_copy_goes_into_the_overview_backdrop() {
        let kdl = niri(&palette("glass", true, ""), &opts("glass", "full"));
        assert!(
            kdl.contains("match namespace=\"^poco-backdrop$\"\n    place-within-backdrop true")
        );
        assert!(!kdl.contains("^poco-wallpaper$"));
    }

    #[test]
    fn the_switcher_highlight_is_the_accent_stronger_on_glass() {
        let calm = niri(&palette("calm", true, ""), &opts("calm", "full"));
        assert!(calm.contains("active-color \"#AEB9CF73\""));
        assert!(calm.contains("urgent-color \"#F0A59B73\""));
        let glass = niri(&palette("glass", true, "#7FD1C7"), &opts("glass", "full"));
        assert!(glass.contains("active-color \"#7FD1C799\""));
    }

    #[test]
    fn gtk_menus_follow_the_version() {
        let p = palette("calm", true, "");
        assert!(gtk(&p, "calm", 4).contains("popover.menu modelbutton {\n  min-height: 32px;"));
        assert!(!gtk(&p, "calm", 4).contains("menu menuitem"));
        assert!(gtk(&p, "calm", 3).contains("menu menuitem {\n  min-height: 28px;"));
        let glass = palette("glass", true, "");
        assert!(gtk(&glass, "glass", 4).contains("@define-color poco_hover alpha(#9DB4FF, 0.22);"));
    }

    #[test]
    fn ghostty_gets_all_sixteen_colours() {
        let out = ghostty(&palette("glass", false, ""));
        assert!(out.contains("palette = 15=#DCE1EA"));
        assert_eq!(out.matches("palette = ").count(), 16);
    }
}
