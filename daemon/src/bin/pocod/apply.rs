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
    Want {
        skin: s("skin"),
        dark,
        accent: s("accent"),
        motion: s("motion"),
        hot_corner: w["hot_corner"].as_bool().unwrap_or(true),
        switcher: w["switcher"].as_str().unwrap_or("alt").to_string(),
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
        },
    );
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
