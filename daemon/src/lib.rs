pub mod chars;
pub mod config;
pub mod dictionary;
pub mod keys;
pub mod mimeapps;
pub mod niri_config;
pub mod notifications;
pub mod providers;
pub mod themes;

use serde_json::{Value, json};
use std::path::PathBuf;

/// Features whose frontend exists while the backend doesn't yet. Their ops start with the key.
const DISABLED: &[(&str, &str)] = &[
    ("words", "Plain words"),
    ("usage", "Usage"),
    ("voice", "Voice"),
    ("chat", "Chats"),
    ("pw", "Bitwarden"),
    ("agent", "Agents"),
    ("menubar", "Searching an app's menu bar"),
];

/// The reply for an op of a disabled feature, which the shell shows in place.
pub fn disabled(op: &str) -> Option<Value> {
    let feature = op.split('.').next()?;
    DISABLED
        .iter()
        .find(|(f, _)| *f == feature)
        .map(|(f, name)| json!({ "disabled": f, "why": format!("{name} isn't built yet") }))
}

/// Puts `item` first in `list`, dropping an older copy (`same`) and anything past `max`.
pub fn remember<T>(list: &mut Vec<T>, item: T, max: usize, same: impl Fn(&T, &T) -> bool) {
    list.retain(|old| !same(old, &item));
    list.insert(0, item);
    list.truncate(max);
}

/// One entry of clipboard history: the text and when it was copied (seconds since the epoch).
#[derive(Clone)]
pub struct Clip {
    pub text: String,
    pub time: u64,
}

/// Drops the entries copied (`time`) more than `expire` seconds before `now`; 0 keeps everything.
pub fn prune_expired<T>(list: &mut Vec<T>, now: u64, expire: u64, time: impl Fn(&T) -> u64) {
    if expire > 0 {
        list.retain(|c| now.saturating_sub(time(c)) < expire);
    }
}

/// A line of the image watcher, `<mime> <path>`, which names a file holding the picture.
pub fn image_line(line: &str) -> Option<(&str, &str)> {
    let (mime, path) = line.trim_end().split_once(' ')?;
    (mime.starts_with("image/") && path.starts_with('/')).then_some((mime, path))
}

pub fn socket_path() -> Result<PathBuf, String> {
    let runtime = std::env::var_os("XDG_RUNTIME_DIR").ok_or("XDG_RUNTIME_DIR is not set")?;
    Ok(PathBuf::from(runtime).join("poco.sock"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn expired_clips_are_pruned() {
        let clip = |time| Clip {
            text: String::new(),
            time,
        };
        let mut list = vec![clip(990), clip(100), clip(0)];
        prune_expired(&mut list, 1000, 0, |c| c.time);
        assert_eq!(list.len(), 3);
        prune_expired(&mut list, 1000, 3600, |c| c.time);
        assert_eq!(list.len(), 3);
        prune_expired(&mut list, 5000, 3600, |c| c.time);
        assert_eq!(list.len(), 0);
        let mut list = vec![clip(990), clip(100)];
        prune_expired(&mut list, 1000, 500, |c| c.time);
        assert_eq!(list.len(), 1);
    }

    #[test]
    fn image_line_parses_mime_and_path() {
        assert_eq!(
            image_line("image/png /run/user/1000/poco-clip.a1b2\n"),
            Some(("image/png", "/run/user/1000/poco-clip.a1b2"))
        );
        assert_eq!(image_line("text/plain /tmp/x"), None);
        assert_eq!(image_line("image/png relative"), None);
        assert_eq!(image_line("image/png"), None);
    }

    #[test]
    fn remembering_moves_a_repeat_to_the_front_and_keeps_the_limit() {
        let mut list = vec!["b", "a", "c"];
        remember(&mut list, "a", 3, |x, y| x == y);
        assert_eq!(list, ["a", "b", "c"]);
        remember(&mut list, "d", 3, |x, y| x == y);
        assert_eq!(list, ["d", "a", "b"]);
    }

    #[test]
    fn ops_of_a_disabled_feature_say_why() {
        assert_eq!(
            disabled("voice.listen").unwrap()["why"],
            "Voice isn't built yet"
        );
        assert!(disabled("config.get").is_none());
    }
}
