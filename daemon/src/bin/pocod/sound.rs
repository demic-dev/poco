//! Shell sounds (board HSound): freedesktop event sounds, few and short, under the same
//! quiet rules as notifications.

use crate::State;
use std::path::PathBuf;
use std::process::Stdio;
use tokio::process::Command;

/// The sounds that still play with Do not disturb on, from the board's table.
const THROUGH_DND: &[&str] = &[
    "dialog-warning",
    "complete",
    "screen-capture",
    "audio-volume-change",
];

/// Plays the event sound `name` (`message-new-instant`, `power-plug`, …) unless it is off
/// or quieted. ponytail: Do not disturb is the only quiet rule; Focus, calls, full screen and
/// screen sharing join it once poco knows about them.
pub fn play(st: &State, name: &str) {
    let cfg = &st.config["sound"];
    if !allowed(cfg, st.dnd, name) {
        return;
    }
    let Some(file) = find(name) else {
        return eprintln!("pocod: sound: no {name} in the freedesktop sound theme");
    };
    let volume = cfg["volume"].as_f64().unwrap_or(0.4);
    let played = Command::new("pw-play")
        .arg("--volume")
        .arg(volume.to_string())
        .arg(&file)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .spawn();
    if let Err(e) = played {
        eprintln!("pocod: sound: pw-play: {e}");
    }
}

/// Whether `name` may play: sounds on, not switched off, and not quieted.
fn allowed(cfg: &serde_json::Value, dnd: bool, name: &str) -> bool {
    let off = cfg["off"]
        .as_array()
        .is_some_and(|off| off.iter().any(|v| v == name));
    cfg["enabled"] == true && !off && (!dnd || THROUGH_DND.contains(&name))
}

/// `POCO_SOUNDS` (set by the package), then the data dirs.
fn find(name: &str) -> Option<PathBuf> {
    let data =
        std::env::var("XDG_DATA_DIRS").unwrap_or_else(|_| "/run/current-system/sw/share".into());
    let dirs = std::env::var("POCO_SOUNDS")
        .into_iter()
        .map(PathBuf::from)
        .chain(
            data.split(':')
                .map(|d| PathBuf::from(d).join("sounds/freedesktop/stereo")),
        );
    dirs.flat_map(|d| ["oga", "ogg", "wav"].map(|ext| d.join(format!("{name}.{ext}"))))
        .find(|f| f.exists())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn do_not_disturb_silences_a_message_but_not_a_problem() {
        let cfg = json!({ "enabled": true, "off": [] });
        assert!(allowed(&cfg, false, "message-new-instant"));
        assert!(!allowed(&cfg, true, "message-new-instant"));
        assert!(allowed(&cfg, true, "dialog-warning"));
    }

    #[test]
    fn a_sound_switched_off_never_plays() {
        let cfg = json!({ "enabled": true, "off": ["audio-volume-change"] });
        assert!(!allowed(&cfg, false, "audio-volume-change"));
        assert!(!allowed(
            &json!({ "enabled": false, "off": [] }),
            false,
            "power-plug"
        ));
    }
}
