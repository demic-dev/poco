//! Writes the themes from pocod::themes where each app reads them, whenever the skin, the
//! theme (auto turns at 07:00 and 19:30), the accent or motion changes. A file is rewritten
//! only when its text changes, so nothing reloads for nothing.

use crate::{Shared, State};
use chrono::Timelike;
use pocod::themes;
use std::path::{Path, PathBuf};
use std::time::Duration;
use tokio::process::Command;

/// How often "auto" checks the time of day.
const TICK: Duration = Duration::from_secs(30);

fn config_home() -> Option<PathBuf> {
    std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".config")))
}

/// Writes `text` to `path` if it differs; true when it did.
fn write(path: &Path, text: &str) -> bool {
    if std::fs::read_to_string(path).is_ok_and(|old| old == text) {
        return false;
    }
    let written = path
        .parent()
        .map_or(Ok(()), std::fs::create_dir_all)
        .and_then(|()| std::fs::write(path, text));
    if let Err(e) = written {
        eprintln!("pocod: {}: {e}", path.display());
    }
    true
}

/// Every Zen profile, the folders holding a prefs.js under ~/.config/zen.
fn zen_profiles(home: &Path) -> Vec<PathBuf> {
    std::fs::read_dir(home.join("zen"))
        .map(|dirs| {
            dirs.flatten()
                .map(|d| d.path())
                .filter(|p| p.join("prefs.js").exists())
                .collect()
        })
        .unwrap_or_default()
}

/// What the themes depend on: the skin, the resolved theme, the accent, motion, and the
/// overview and switcher settings niri's file carries.
#[derive(Clone, PartialEq)]
struct Want {
    skin: String,
    dark: bool,
    accent: String,
    motion: String,
    hot_corner: bool,
    switcher: String,
    pointer_size: u64,
    pointer_style: String,
    pointer_fill: String,
    pointer_outline: String,
    hide_typing: bool,
    hide_still: u64,
    primary_paste: bool,
    /// The `[keys]` table as JSON text, so the wanted state stays comparable.
    keys: String,
}

fn wanted(st: &State) -> Want {
    let a = &st.config["appearance"];
    let now = chrono::Local::now();
    let dark = themes::is_dark(
        a["theme"].as_str().unwrap_or("auto"),
        now.hour() * 60 + now.minute(),
    );
    let s = |k: &str| a[k].as_str().unwrap_or_default().to_string();
    let w = &st.config["windows"];
    let ptr = &st.config["pointer"];
    let ps = |k: &str| ptr[k].as_str().unwrap_or_default().to_string();
    Want {
        skin: s("skin"),
        dark,
        accent: s("accent"),
        motion: s("motion"),
        hot_corner: w["hot_corner"].as_bool().unwrap_or(true),
        switcher: w["switcher"].as_str().unwrap_or("alt").to_string(),
        pointer_size: ptr["size"].as_u64().unwrap_or(24),
        pointer_style: ps("style"),
        pointer_fill: ps("fill"),
        pointer_outline: ps("outline"),
        hide_typing: ptr["hide_typing"].as_bool().unwrap_or(true),
        hide_still: ptr["hide_still"].as_u64().unwrap_or(1),
        primary_paste: st.config["clipboard"]["primary"] != "off",
        keys: st.config["keys"].to_string(),
    }
}

/// Renders the pointer theme into ~/.local/share/icons/poco in these colours, unless it is
/// there already. It shadows the packaged theme of the same name, which is in calm's colours.
async fn cursors(fill: &str, line: &str, accent: &str, shadow: &str) {
    let Some(src) = std::env::var_os("POCO_CURSORS") else {
        eprintln!("pocod: POCO_CURSORS is not set, so the pointer keeps its colours");
        return;
    };
    let Some(data) = std::env::var_os("XDG_DATA_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".local/share")))
    else {
        return;
    };
    let out = data.join("icons/poco");
    let stamp = format!("{fill} {line} {accent} {shadow}\n");
    if std::fs::read_to_string(out.join("colours")).is_ok_and(|old| old == stamp) {
        return;
    }
    match Command::new("poco-cursors")
        .arg(&src)
        .arg(&out)
        .args([fill, line, accent, shadow])
        .status()
        .await
    {
        Ok(s) if s.success() => {
            write(&out.join("colours"), &stamp);
        }
        Ok(s) => eprintln!("pocod: poco-cursors: {s}"),
        Err(e) => eprintln!("pocod: poco-cursors: {e}"),
    }
}

async fn apply(want: &Want, dark_changed: bool) {
    let Some(home) = config_home() else { return };
    let (skin, dark) = (want.skin.as_str(), want.dark);
    let p = themes::palette(skin, dark, &want.accent);
    let niri = themes::niri(
        &p,
        &themes::NiriOptions {
            skin,
            motion: &want.motion,
            hot_corner: want.hot_corner,
            switcher: &want.switcher,
            pointer_size: want.pointer_size,
            hide_typing: want.hide_typing,
            hide_still: want.hide_still,
            keys: &serde_json::from_str(&want.keys).unwrap_or_default(),
        },
    );
    let (fill, line, shadow) = themes::pointer(
        skin,
        &want.pointer_style,
        &want.pointer_fill,
        &want.pointer_outline,
    );
    cursors(fill, line, &p.accent, shadow).await;
    let qt = themes::qtct(&p);
    for (path, text) in [
        ("gtk-3.0/poco.css", themes::gtk(&p, skin, 3)),
        ("gtk-4.0/poco.css", themes::gtk(&p, skin, 4)),
        ("zathura/pocorc", themes::zathura(&p)),
        ("qt5ct/colors/poco.conf", qt.clone()),
        ("qt6ct/colors/poco.conf", qt),
        ("vesktop/themes/poco.theme.css", themes::vesktop(&p)),
        ("niri/poco.kdl", niri),
    ] {
        write(&home.join(path), &text);
    }
    let zen = themes::zen(&p);
    for profile in zen_profiles(&home) {
        write(&profile.join("chrome/poco.css"), &zen);
    }
    if write(&home.join("ghostty/themes/poco"), &themes::ghostty(&p)) {
        // Ghostty rereads its config on SIGUSR2. A first argument starting with + is a CLI
        // action with no handler, which the signal would end.
        let _ = Command::new("pkill")
            .args(["-USR2", "-f", r"^([^ ]*/)?\.?ghostty(-wrapped)?( [^+]|$)"])
            .status()
            .await;
    }
    // GTK reads the pointer from here; niri's poco.kdl tells every other app.
    for (key, value) in [
        (
            "/org/gnome/desktop/interface/cursor-theme",
            "'poco'".to_string(),
        ),
        (
            "/org/gnome/desktop/interface/cursor-size",
            want.pointer_size.to_string(),
        ),
        (
            "/org/gnome/desktop/interface/gtk-enable-primary-paste",
            want.primary_paste.to_string(),
        ),
    ] {
        if let Err(e) = Command::new("dconf")
            .args(["write", key, &value])
            .status()
            .await
        {
            eprintln!("pocod: dconf: {e}");
        }
    }
    if dark_changed {
        // GTK, libadwaita and browsers follow these, through the settings portal.
        let scheme = if dark { "'prefer-dark'" } else { "'default'" };
        let gtk3 = if dark {
            "'adw-gtk3-dark'"
        } else {
            "'adw-gtk3'"
        };
        for (key, value) in [
            ("/org/gnome/desktop/interface/color-scheme", scheme),
            ("/org/gnome/desktop/interface/gtk-theme", gtk3),
        ] {
            if let Err(e) = Command::new("dconf")
                .args(["write", key, value])
                .status()
                .await
            {
                eprintln!("pocod: dconf: {e}");
            }
        }
    }
}

pub async fn watch(state: Shared) {
    let changed = state.lock().await.themes.clone();
    let mut applied: Option<Want> = None;
    loop {
        let want = wanted(&*state.lock().await);
        if applied.as_ref() != Some(&want) {
            let dark_changed = applied.as_ref().is_none_or(|a| a.dark != want.dark);
            apply(&want, dark_changed).await;
            applied = Some(want);
        }
        tokio::select! {
            () = changed.notified() => {}
            () = tokio::time::sleep(TICK) => {}
        }
    }
}
