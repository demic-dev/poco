//! poco's keys: the table behind the binds block of niri's poco.kdl, and the rules for the
//! combos a user records over them (config.toml's `[keys]`).

use serde_json::Value;

pub struct Key {
    pub id: &'static str,
    pub label: &'static str,
    /// In niri's syntax: `Mod+Space`.
    pub combo: &'static str,
    /// The bind's properties: `allow-when-locked=true`, or none.
    pub flags: &'static str,
    /// The niri action, as it is written between the braces.
    pub action: &'static str,
}

const fn key(
    id: &'static str,
    label: &'static str,
    combo: &'static str,
    flags: &'static str,
    action: &'static str,
) -> Key {
    Key {
        id,
        label,
        combo,
        flags,
        action,
    }
}

pub const KEYS: &[Key] = &[
    key(
        "palette",
        "Open palette",
        "Mod+Space",
        "",
        "spawn \"poco\" \"ui\" \"surface=palette\"",
    ),
    key(
        "push_to_talk",
        "Push to talk",
        "Mod+V",
        "",
        "spawn \"poco\" \"ui\" \"surface=palette\" \"mode=voice\"",
    ),
    key(
        "chars",
        "Emoji and characters",
        "Mod+Semicolon",
        "",
        "spawn \"poco\" \"ui\" \"surface=palette\" \"mode=chars\"",
    ),
    key(
        "peek",
        "Peek strip",
        "Mod+B",
        "",
        "spawn \"poco\" \"ui\" \"surface=peek\"",
    ),
    key(
        "notifications",
        "Notifications",
        "Mod+N",
        "",
        "spawn \"poco\" \"ui\" \"surface=panel\" \"column=notifications\"",
    ),
    key(
        "controls",
        "Control center",
        "Mod+C",
        "",
        "spawn \"poco\" \"ui\" \"surface=panel\" \"column=controls\"",
    ),
    key(
        "player",
        "Player",
        "Mod+Period",
        "",
        "spawn \"poco\" \"ui\" \"surface=player\"",
    ),
    key(
        "session",
        "Session menu",
        "Mod+Escape",
        "",
        "spawn \"poco\" \"ui\" \"surface=session\"",
    ),
    key(
        "window_menu",
        "Window menu",
        "Mod+M",
        "",
        "spawn \"poco\" \"ui\" \"surface=menu\" \"of=window\"",
    ),
    key(
        "switch_layout",
        "Switch layout",
        "Mod+Shift+Space",
        "",
        "switch-layout \"next\"",
    ),
    key(
        "power_button",
        "Power button",
        "XF86PowerOff",
        "allow-when-locked=true",
        "spawn \"poco\" \"power.button\"",
    ),
    key(
        "inspector",
        "Inspector",
        "Mod+Shift+I",
        "",
        "spawn \"poco\" \"ui\" \"surface=inspect\"",
    ),
    key(
        "activity",
        "Activity",
        "Ctrl+Shift+Escape",
        "",
        "spawn \"poco\" \"ui\" \"surface=palette\" \"mode=activity\"",
    ),
    key(
        "lock",
        "Lock",
        "Mod+L",
        "allow-when-locked=true",
        "spawn \"poco\" \"session.lock\"",
    ),
    key(
        "dnd",
        "Do not disturb",
        "Mod+D",
        "",
        "spawn \"poco\" \"dnd.toggle\"",
    ),
    key("undo", "Undo", "Mod+Z", "", "spawn \"poco\" \"undo\""),
    key("redo", "Redo", "Mod+Shift+Z", "", "spawn \"poco\" \"redo\""),
    key(
        "notification_open",
        "Open the notification",
        "Mod+Return",
        "",
        "spawn \"poco\" \"ui\" \"surface=toast\" \"do=open\"",
    ),
    key(
        "notification_second",
        "The notification's second action",
        "Mod+Shift+Return",
        "",
        "spawn \"poco\" \"ui\" \"surface=toast\" \"do=second\"",
    ),
    key(
        "notification_dismiss",
        "Dismiss the notification",
        "Mod+BackSpace",
        "",
        "spawn \"poco\" \"ui\" \"surface=toast\" \"do=dismiss\"",
    ),
    key(
        "capture",
        "Screenshot bar",
        "Print",
        "",
        "spawn \"poco\" \"ui\" \"surface=capture\"",
    ),
    key(
        "capture_region",
        "Screenshot, region",
        "Shift+Print",
        "",
        "spawn \"poco\" \"ui\" \"surface=capture\" \"now=region\"",
    ),
    key(
        "capture_window",
        "Screenshot, window",
        "Alt+Print",
        "",
        "spawn \"poco\" \"ui\" \"surface=capture\" \"now=window\"",
    ),
    key(
        "capture_region_mod",
        "Screenshot, region",
        "Mod+Shift+S",
        "",
        "spawn \"poco\" \"ui\" \"surface=capture\" \"now=region\"",
    ),
    key(
        "record",
        "Start or stop recording",
        "Mod+Shift+R",
        "",
        "spawn \"poco\" \"capture.toggle\"",
    ),
    key(
        "record_pause",
        "Pause recording",
        "Mod+Shift+P",
        "",
        "spawn \"poco\" \"capture.pause\"",
    ),
    key(
        "notification_copy",
        "Copy from the notification",
        "Mod+Shift+C",
        "",
        "spawn \"poco\" \"ui\" \"surface=toast\" \"do=copy\"",
    ),
    key(
        "chat_1",
        "Pinned chat 1",
        "Mod+Alt+1",
        "",
        "spawn \"poco\" \"ui\" \"surface=palette\" \"mode=people\"",
    ),
    key(
        "chat_2",
        "Pinned chat 2",
        "Mod+Alt+2",
        "",
        "spawn \"poco\" \"ui\" \"surface=palette\" \"mode=people\"",
    ),
    key(
        "chat_3",
        "Pinned chat 3",
        "Mod+Alt+3",
        "",
        "spawn \"poco\" \"ui\" \"surface=palette\" \"mode=people\"",
    ),
    key(
        "chat_4",
        "Pinned chat 4",
        "Mod+Alt+4",
        "",
        "spawn \"poco\" \"ui\" \"surface=palette\" \"mode=people\"",
    ),
    key(
        "chat_5",
        "Pinned chat 5",
        "Mod+Alt+5",
        "",
        "spawn \"poco\" \"ui\" \"surface=palette\" \"mode=people\"",
    ),
    key(
        "chat_6",
        "Pinned chat 6",
        "Mod+Alt+6",
        "",
        "spawn \"poco\" \"ui\" \"surface=palette\" \"mode=people\"",
    ),
    key(
        "chat_7",
        "Pinned chat 7",
        "Mod+Alt+7",
        "",
        "spawn \"poco\" \"ui\" \"surface=palette\" \"mode=people\"",
    ),
    key(
        "chat_8",
        "Pinned chat 8",
        "Mod+Alt+8",
        "",
        "spawn \"poco\" \"ui\" \"surface=palette\" \"mode=people\"",
    ),
    key(
        "chat_9",
        "Pinned chat 9",
        "Mod+Alt+9",
        "",
        "spawn \"poco\" \"ui\" \"surface=palette\" \"mode=people\"",
    ),
    key(
        "volume_up",
        "Volume up",
        "XF86AudioRaiseVolume",
        "allow-when-locked=true",
        "spawn \"poco\" \"volume.step\" \"by=5\"",
    ),
    key(
        "volume_down",
        "Volume down",
        "XF86AudioLowerVolume",
        "allow-when-locked=true",
        "spawn \"poco\" \"volume.step\" \"by=-5\"",
    ),
    key(
        "mute",
        "Mute",
        "XF86AudioMute",
        "allow-when-locked=true",
        "spawn \"poco\" \"volume.mute\"",
    ),
    key(
        "mic_up",
        "Mic volume up",
        "Mod+XF86AudioRaiseVolume",
        "allow-when-locked=true",
        "spawn \"poco\" \"volume.step\" \"by=5\" \"input=true\"",
    ),
    key(
        "mic_down",
        "Mic volume down",
        "Mod+XF86AudioLowerVolume",
        "allow-when-locked=true",
        "spawn \"poco\" \"volume.step\" \"by=-5\" \"input=true\"",
    ),
    key(
        "mic_mute",
        "Mute the mic",
        "Mod+XF86AudioMute",
        "repeat=false allow-when-locked=true",
        "spawn \"poco\" \"volume.mute\" \"input=true\"",
    ),
    key(
        "brightness_up",
        "Brightness up",
        "XF86MonBrightnessUp",
        "allow-when-locked=true",
        "spawn \"poco\" \"brightness.step\" \"by=5\"",
    ),
    key(
        "brightness_down",
        "Brightness down",
        "XF86MonBrightnessDown",
        "allow-when-locked=true",
        "spawn \"poco\" \"brightness.step\" \"by=-5\"",
    ),
    key(
        "kbd_up",
        "Keyboard light up",
        "Mod+XF86MonBrightnessUp",
        "allow-when-locked=true",
        "spawn \"poco\" \"kbd.step\" \"by=10\"",
    ),
    key(
        "kbd_down",
        "Keyboard light down",
        "Mod+XF86MonBrightnessDown",
        "allow-when-locked=true",
        "spawn \"poco\" \"kbd.step\" \"by=-10\"",
    ),
    key(
        "media_next",
        "Next track",
        "XF86AudioNext",
        "allow-when-locked=true",
        "spawn \"poco\" \"ui\" \"surface=media\" \"do=next\"",
    ),
    key(
        "media_prev",
        "Previous track",
        "XF86AudioPrev",
        "allow-when-locked=true",
        "spawn \"poco\" \"ui\" \"surface=media\" \"do=prev\"",
    ),
    key(
        "media_play",
        "Play or pause",
        "XF86AudioPlay",
        "allow-when-locked=true",
        "spawn \"poco\" \"ui\" \"surface=media\" \"do=toggle\"",
    ),
    key(
        "media_pause",
        "Play or pause",
        "XF86AudioPause",
        "allow-when-locked=true",
        "spawn \"poco\" \"ui\" \"surface=media\" \"do=toggle\"",
    ),
];

/// The combo a key has now, given config.toml's `[keys]`: the entry when set (`""` is removed, so
/// None), else its default.
pub fn combo(keys: &Value, key: &Key) -> Option<String> {
    let set = keys[key.id].as_str().unwrap_or(key.combo);
    (!set.is_empty()).then(|| set.to_string())
}

/// The binds block of poco.kdl, in the table's order.
pub fn binds(keys: &Value) -> String {
    KEYS.iter()
        .filter_map(|k| {
            let combo = combo(keys, k)?;
            let flags = if k.flags.is_empty() {
                String::new()
            } else {
                format!("{} ", k.flags)
            };
            Some(format!("    {combo} {flags}{{ {}; }}\n", k.action))
        })
        .collect()
}

fn modifier(name: &str) -> Option<&'static str> {
    Some(match name.to_ascii_lowercase().as_str() {
        "mod" | "super" | "win" => "Mod",
        "ctrl" | "control" => "Ctrl",
        "alt" => "Alt",
        "shift" => "Shift",
        _ => return None,
    })
}

const ORDER: [&str; 4] = ["Mod", "Ctrl", "Alt", "Shift"];

/// The form two combos are compared in: modifiers in a fixed order, `Super` as `Mod`, the key
/// without regard to case. Two combos clash when these match.
pub fn normalize(combo: &str) -> String {
    let mut parts: Vec<&str> = combo.split('+').collect();
    let key = parts.pop().unwrap_or_default();
    let mods: Vec<_> = parts.iter().filter_map(|m| modifier(m)).collect();
    let mut out: Vec<&str> = ORDER.into_iter().filter(|m| mods.contains(m)).collect();
    let key = key.to_ascii_lowercase();
    out.push(&key);
    out.join("+")
}

/// A key that works without a modifier.
fn standalone(key: &str) -> bool {
    let key = key.to_ascii_lowercase();
    ["print", "pause", "insert"].contains(&key.as_str())
        || key.starts_with("xf86")
        || key
            .strip_prefix('f')
            .and_then(|n| n.parse::<u8>().ok())
            .is_some_and(|n| (1..=24).contains(&n))
}

/// Known modifiers, one key, and a modifier unless the key is one that works alone.
pub fn valid(combo: &str) -> bool {
    let mut parts: Vec<&str> = combo.split('+').collect();
    let key = parts.pop().unwrap_or_default();
    key.chars().all(|c| c.is_ascii_alphanumeric() || c == '_')
        && !key.is_empty()
        && parts.iter().all(|m| modifier(m).is_some())
        && (!parts.is_empty() || standalone(key))
}

fn keycap(key: &str) -> String {
    match key {
        "Escape" => "esc".into(),
        "Return" => "↵".into(),
        "BackSpace" => "⌫".into(),
        "Semicolon" => ";".into(),
        "Period" => ".".into(),
        "Comma" => ",".into(),
        "Slash" => "/".into(),
        "Minus" => "-".into(),
        "Equal" => "=".into(),
        "Apostrophe" => "'".into(),
        "Backslash" => "\\".into(),
        "Grave" | "grave" => "`".into(),
        "BracketLeft" => "[".into(),
        "BracketRight" => "]".into(),
        "XF86AudioRaiseVolume" => "volume up".into(),
        "XF86AudioLowerVolume" => "volume down".into(),
        "XF86AudioMute" => "mute".into(),
        "XF86MonBrightnessUp" => "brightness up".into(),
        "XF86MonBrightnessDown" => "brightness down".into(),
        "XF86AudioNext" => "next".into(),
        "XF86AudioPrev" => "previous".into(),
        "XF86AudioPlay" => "play".into(),
        "XF86AudioPause" => "pause".into(),
        "XF86PowerOff" => "power".into(),
        other => other.strip_prefix("XF86").unwrap_or(other).to_lowercase(),
    }
}

/// The form `kit/Key.qml` draws: `mod+shift+↵`.
pub fn display(combo: &str) -> String {
    let mut parts: Vec<&str> = combo.split('+').collect();
    let key = parts.pop().unwrap_or_default();
    let mut caps: Vec<String> = ORDER
        .into_iter()
        .filter(|m| parts.iter().any(|p| modifier(p) == Some(m)))
        .map(str::to_lowercase)
        .collect();
    caps.push(keycap(key));
    caps.join("+")
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn every_bind_of_poco_kdl_is_in_the_table() {
        let kdl = crate::themes::niri(
            &crate::themes::palette("calm", true, ""),
            &crate::themes::NiriOptions {
                skin: "calm",
                motion: "full",
                hot_corner: true,
                switcher: "alt",
                pointer_size: 24,
                hide_typing: true,
                hide_still: 1,
                keys: &json!({}),
            },
        );
        for k in KEYS {
            let line = format!("    {} ", k.combo);
            assert_eq!(kdl.matches(&line).count(), 1, "{}", k.id);
        }
    }

    #[test]
    fn the_table_has_no_two_keys_with_one_id_or_combo() {
        for (i, a) in KEYS.iter().enumerate() {
            for b in &KEYS[i + 1..] {
                assert_ne!(a.id, b.id);
                assert_ne!(normalize(a.combo), normalize(b.combo), "{}", a.id);
            }
        }
        assert!(KEYS.iter().all(|k| valid(k.combo)));
    }

    #[test]
    fn removed_keys_have_no_bind_and_overrides_replace_the_default() {
        let keys = json!({ "palette": "Ctrl+Alt+K", "dnd": "" });
        let binds = binds(&keys);
        assert!(binds.contains("    Ctrl+Alt+K { spawn \"poco\" \"ui\" \"surface=palette\"; }\n"));
        assert!(!binds.contains("Mod+Space "));
        assert!(!binds.contains("dnd.toggle"));
        assert!(binds.contains("Mod+L allow-when-locked=true {"));
    }

    #[test]
    fn super_and_mod_clash() {
        assert_eq!(normalize("Super+Shift+t"), normalize("Shift+Mod+T"));
        assert_ne!(normalize("Mod+T"), normalize("Ctrl+T"));
    }

    #[test]
    fn plain_letter_is_not_valid() {
        assert!(!valid("K"));
        assert!(!valid("Hyper+K"));
        assert!(!valid("Mod+"));
        assert!(!valid("Mod+K+L"));
        assert!(valid("Ctrl+Alt+K"));
    }

    #[test]
    fn print_alone_is_valid() {
        assert!(valid("Print"));
        assert!(valid("F13"));
        assert!(valid("XF86Launch1"));
        assert!(!valid("F25"));
    }

    #[test]
    fn display_uses_keycap_names() {
        assert_eq!(display("Mod+Shift+Return"), "mod+shift+↵");
        assert_eq!(display("Mod+Semicolon"), "mod+;");
        assert_eq!(display("Ctrl+Shift+Escape"), "ctrl+shift+esc");
        assert_eq!(display("Mod+XF86AudioRaiseVolume"), "mod+volume up");
        assert_eq!(display("Super+Alt+4"), "mod+alt+4");
    }
}
