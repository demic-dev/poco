pub mod chars;
pub mod config;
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
    ("capture", "Screenshot and recording"),
    ("chat", "Chats"),
    ("pw", "Bitwarden"),
    ("headphones", "Headphones"),
    ("phone", "Phone"),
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

pub fn socket_path() -> Result<PathBuf, String> {
    let runtime = std::env::var_os("XDG_RUNTIME_DIR").ok_or("XDG_RUNTIME_DIR is not set")?;
    Ok(PathBuf::from(runtime).join("poco.sock"))
}

#[cfg(test)]
mod tests {
    use super::*;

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
