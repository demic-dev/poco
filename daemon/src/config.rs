//! `~/.config/poco/config.toml`: defaults, validation and edits that keep comments.

use serde_json::Value;
use toml_edit::{DocumentMut, Item};

pub const DEFAULTS: &str = r##"[appearance]
skin = "calm"
theme = "auto"
accent = ""
motion = "full"
wallpaper = ""
keys = "pc"
font = ""
mono = ""
frost = 0.5
corners = "soft"
text = 1.0
density = "comfortable"

[palette]
off = []
preview = true
rows = 8
position = "centre"
width = "narrow"
matching = "fuzzy"
learn = true
web = false

[control]
order = ["wifi", "bt", "dnd", "power", "espresso", "night", "volume", "mic", "brightness", "media"]
hidden = []

[strip]
mode = "hidden"
edge = true
date = true
names = false
segments = ["workspaces", "clock", "status", "unread", "media"]
screen = "primary"

[region]
clock = "24"
week = "mon"

[pointer]
size = 24
style = "skin"
fill = "#F2D04A"
outline = "#0B0C0F"
hide_typing = true
hide_still = 1

[windows]
hot_corner = true
switcher = "alt"

[activity]
cpu = 80
cpu_minutes = 2
heat = 90
ignore = []

[espresso]
low_battery = true
heat = true
lock = true

[notifications]
toast = 6
schedule = false
through = ["critical"]

[clipboard]
keep = true
max = 100
skip_secrets = true
expire = 0
images = false
primary = "separate"

[power]
saver_below = false
warn = 10
lid = "suspend"
button = "session"
limit = false

[lock]
on_suspend = true
notifications = "count"
media = true
blur = false

[privacy]
dot = true
names = false

[accessibility]
thick_focus = false
solid = false
contrast = false

[nightlight]
schedule = "sun"
from = "19:30"
to = "07:00"
warmth = 4000
tint = 0.6

[idle]
lock = 300
suspend = 600
dim = 120

[characters]
skin_tone = "none"
languages = ["en"]
tips = true
favourites = ["—", "→", "é", "°", "✓"]

[translate]
# A LibreTranslate server, "https://tools.lan"; "" turns Translate off.
url = ""

[define]
# "ita-eng" (FreeDict, DICT) or "wikdict:fr-en" (WikDict, StarDict). pocod downloads what is
# listed and removes the rest.
dictionaries = []

[capture]
save = true
folder = "~/Pictures/Screenshots"
name = "%Y-%m-%d_%H%M%S"
format = "png"
copy = true
pointer = false
video = "mp4"
fps = 60
mic = true
system = true
countdown = 3

[phone]
messages = true
contacts = true

[sound]
enabled = true
volume = 0.4
over = false
off = ["audio-volume-change", "device-added"]
"##;

const CHOICES: &[(&str, &[&str])] = &[
    ("appearance.skin", &["calm", "glass"]),
    ("appearance.theme", &["dark", "light", "auto"]),
    ("appearance.motion", &["full", "reduced", "off"]),
    ("appearance.keys", &["pc", "mac"]),
    ("appearance.corners", &["square", "soft", "round"]),
    ("appearance.density", &["comfortable", "compact"]),
    ("palette.position", &["centre", "top"]),
    ("palette.width", &["narrow", "wide", "full"]),
    ("palette.matching", &["exact", "fuzzy", "loose"]),
    ("strip.screen", &["primary", "focused"]),
    ("clipboard.primary", &["separate", "merged", "off"]),
    ("capture.format", &["png", "jpg"]),
    ("capture.video", &["mp4", "webm", "gif"]),
    ("strip.mode", &["hidden", "events", "always"]),
    ("windows.switcher", &["alt", "mod", "palette", "off"]),
    ("region.clock", &["24", "12"]),
    ("region.week", &["mon", "sun", "sat"]),
    ("lock.notifications", &["hide", "count", "full"]),
    ("power.lid", &["suspend", "lock", "nothing"]),
    ("power.button", &["session", "suspend", "off", "nothing"]),
    ("nightlight.schedule", &["sun", "custom", "always"]),
    ("pointer.style", &["skin", "inverted", "custom"]),
    (
        "characters.skin_tone",
        &[
            "none",
            "light",
            "medium-light",
            "medium",
            "medium-dark",
            "dark",
        ],
    ),
];

/// A FreeDict name (`ita-eng`) or a WikDict one (`wikdict:fr-en`).
fn dictionary_name(name: &str) -> bool {
    let (code, pair) = match name.strip_prefix("wikdict:") {
        Some(pair) => (2, pair),
        None => (3, name),
    };
    let mut parts = pair.split('-');
    let mut language = || {
        parts
            .next()
            .is_some_and(|l| l.len() == code && l.bytes().all(|b| b.is_ascii_lowercase()))
    };
    language() && language() && parts.next().is_none()
}

/// Reads `user` over the defaults. A config with any problem is rejected whole,
/// so a bad value is never applied half-way.
pub fn load(user: &str) -> Result<Value, Vec<String>> {
    let mut merged: Value = toml_edit::de::from_str(DEFAULTS).expect("the defaults parse");
    let user: Value = toml_edit::de::from_str(user).map_err(|e| vec![e.to_string()])?;
    merge(&mut merged, user);
    let problems = validate(&merged);
    if problems.is_empty() {
        Ok(merged)
    } else {
        Err(problems)
    }
}

/// Sets `key` (dotted, as in `appearance.skin`) in `user` and returns the new text.
/// Comments, order and the value's own trailing comment survive.
pub fn set(user: &str, key: &str, value: &Value) -> Result<String, Vec<String>> {
    if !key.contains('.') {
        return Err(vec![format!("{key}: expected section.key")]);
    }
    let text = edit(user, key, value)?;
    load(&text)?;
    Ok(text)
}

/// `set` on any TOML file, without checking the result against config.toml's rules. A key
/// without a dot is a top-level one.
pub fn edit(user: &str, key: &str, value: &Value) -> Result<String, Vec<String>> {
    let mut doc: DocumentMut = user
        .parse()
        .map_err(|e: toml_edit::TomlError| vec![e.to_string()])?;
    let (path, name) = key.rsplit_once('.').unwrap_or(("", key));
    let empty = doc.as_table().is_empty();
    let mut table = doc.as_table_mut();
    for part in path.split('.').filter(|p| !p.is_empty()) {
        table = table
            .entry(part)
            .or_insert(toml_edit::table())
            .as_table_mut()
            .ok_or_else(|| vec![format!("{part}: not a table")])?;
    }
    let mut new = to_toml(value).ok_or_else(|| {
        vec![format!(
            "{key}: expected a string, number, boolean or list of them"
        )]
    })?;
    if let Some(old) = table.get(name).and_then(Item::as_value) {
        *new.decor_mut() = old.decor().clone();
    }
    table.insert(name, Item::Value(new));
    // In a file of only comments toml_edit keeps them as the document's trailing text, which it
    // writes after the tables: move them in front of the first table instead.
    if empty {
        let comments = doc.trailing().as_str().unwrap_or_default().to_string();
        doc.set_trailing("");
        let first = path.split('.').next().unwrap_or(path);
        if let Some(t) = doc.get_mut(first).and_then(Item::as_table_mut) {
            t.decor_mut().set_prefix(comments);
        }
    }
    Ok(doc.to_string())
}

/// Removes `key` from `user`, so it falls back to its default. Comments elsewhere survive.
pub fn unset(user: &str, key: &str) -> Result<String, Vec<String>> {
    let mut doc: DocumentMut = user
        .parse()
        .map_err(|e: toml_edit::TomlError| vec![e.to_string()])?;
    let Some((path, name)) = key.rsplit_once('.') else {
        return Err(vec![format!("{key}: expected section.key")]);
    };
    let mut table = Some(doc.as_table_mut());
    for part in path.split('.') {
        table = table
            .and_then(|t| t.get_mut(part))
            .and_then(Item::as_table_mut);
    }
    if let Some(table) = table {
        table.remove(name);
    }
    // A table left empty goes too, innermost first.
    let parts: Vec<&str> = path.split('.').collect();
    for depth in (1..=parts.len()).rev() {
        let (outer, last) = parts[..depth].split_at(depth - 1);
        let mut parent = Some(doc.as_table_mut());
        for part in outer {
            parent = parent
                .and_then(|t| t.get_mut(part))
                .and_then(Item::as_table_mut);
        }
        let Some(parent) = parent else { break };
        if !parent
            .get(last[0])
            .and_then(Item::as_table)
            .is_some_and(|t| t.is_empty())
        {
            break;
        }
        parent.remove(last[0]);
    }
    Ok(doc.to_string())
}

/// A setting's short name: appearance keys by name alone, others with their section,
/// as in `accent` and `idle lock`.
pub fn short(key: &str) -> String {
    let parts: Vec<&str> = key.split('.').collect();
    match parts.as_slice() {
        ["appearance", last] => (*last).to_string(),
        [.., parent, last] => format!("{parent} {last}"),
        _ => key.to_string(),
    }
    .replace('_', " ")
}

/// The line (from 1) that sets `key` in the user's file, if it does: `name = ` inside its
/// `[section]`.
pub fn line_of(user: &str, key: &str) -> Option<usize> {
    let (section, name) = key.rsplit_once('.')?;
    let mut current = String::new();
    for (i, line) in user.lines().enumerate() {
        let t = line.trim();
        if let Some(head) = t.strip_prefix('[').and_then(|h| h.split(']').next()) {
            current = head.trim().to_string();
        } else if current == section
            && t.split('=').next().is_some_and(|k| k.trim() == name)
            && t.contains('=')
        {
            return Some(i + 1);
        }
    }
    None
}

/// The value `key` has in the user's own file, if it sets it.
pub fn user_value(user: &str, key: &str) -> Option<Value> {
    let doc: Value = toml_edit::de::from_str(user).ok()?;
    key.split('.')
        .try_fold(&doc, |v, part| v.get(part))
        .cloned()
}

/// The settings that differ between two versions of config.toml, by short name:
/// `accent`, `idle lock`. None when either doesn't parse.
pub fn changed(old: &str, new: &str) -> Option<Vec<String>> {
    fn flatten(prefix: &str, v: &Value, out: &mut Vec<(String, Value)>) {
        match v.as_object() {
            Some(table) => {
                for (k, v) in table {
                    let key = if prefix.is_empty() {
                        k.clone()
                    } else {
                        format!("{prefix}.{k}")
                    };
                    flatten(&key, v, out);
                }
            }
            None => out.push((prefix.to_string(), v.clone())),
        }
    }
    let (mut a, mut b) = (Vec::new(), Vec::new());
    flatten("", &toml_edit::de::from_str(old).ok()?, &mut a);
    flatten("", &toml_edit::de::from_str(new).ok()?, &mut b);
    let mut names: Vec<String> = Vec::new();
    for (key, _) in a.iter().chain(&b) {
        let before = a.iter().find(|(k, _)| k == key).map(|(_, v)| v);
        let after = b.iter().find(|(k, _)| k == key).map(|(_, v)| v);
        if before == after {
            continue;
        }
        let name = short(key);
        if !names.contains(&name) {
            names.push(name);
        }
    }
    Some(names)
}

fn merge(base: &mut Value, over: Value) {
    match (base, over) {
        (Value::Object(base), Value::Object(over)) => {
            for (k, v) in over {
                merge(base.entry(k).or_insert(Value::Null), v);
            }
        }
        (base, over) => *base = over,
    }
}

fn validate(config: &Value) -> Vec<String> {
    let mut problems = Vec::new();
    for (key, choices) in CHOICES {
        if !get(config, key)
            .as_str()
            .is_some_and(|s| choices.contains(&s))
        {
            problems.push(format!("{key}: expected {}", one_of(choices)));
        }
    }
    if !get(config, "appearance.accent")
        .as_str()
        .is_some_and(|s| s.is_empty() || is_hex(s))
    {
        problems.push(
            r##"appearance.accent: expected a colour like "#9DB4FF", or "" for the skin's own"##
                .into(),
        );
    }
    if !get(config, "pointer.size")
        .as_u64()
        .is_some_and(|s| [24, 32, 48, 64, 96].contains(&s))
    {
        problems.push("pointer.size: expected 24, 32, 48, 64 or 96 pixels".into());
    }
    for key in ["pointer.fill", "pointer.outline"] {
        if !get(config, key).as_str().is_some_and(is_hex) {
            problems.push(format!(r##"{key}: expected a colour like "#F2D04A""##));
        }
    }
    if !get(config, "pointer.hide_typing").is_boolean() {
        problems.push("pointer.hide_typing: expected true or false".into());
    }
    if !get(config, "pointer.hide_still").is_u64() {
        problems.push("pointer.hide_still: expected seconds, or 0 for never".into());
    }
    for key in ["appearance.font", "appearance.mono"] {
        if !get(config, key).is_string() {
            problems.push(format!(
                r#"{key}: expected a font family, or "" for the skin's own"#
            ));
        }
    }
    if !get(config, "appearance.wallpaper").is_string() {
        problems.push(r#"appearance.wallpaper: expected a path, or "" for blooms"#.into());
    }
    for key in ["espresso.low_battery", "espresso.heat", "espresso.lock"] {
        if !get(config, key).is_boolean() {
            problems.push(format!("{key}: expected true or false"));
        }
    }
    if !get(config, "notifications.toast")
        .as_u64()
        .is_some_and(|s| [4, 6, 10].contains(&s))
    {
        problems.push("notifications.toast: expected 4, 6 or 10 seconds".into());
    }
    for key in ["idle.lock", "idle.suspend", "idle.dim"] {
        if !get(config, key).is_u64() {
            problems.push(format!("{key}: expected seconds, or 0 for never"));
        }
    }
    for key in ["capture.folder", "capture.name"] {
        if !get(config, key).as_str().is_some_and(|s| !s.is_empty()) {
            problems.push(format!("{key}: expected a path or a name"));
        }
    }
    if !get(config, "capture.fps")
        .as_u64()
        .is_some_and(|f| [30, 60].contains(&f))
    {
        problems.push("capture.fps: expected 30 or 60".into());
    }
    if !get(config, "capture.countdown")
        .as_u64()
        .is_some_and(|s| [0, 3, 5].contains(&s))
    {
        problems.push("capture.countdown: expected 0, 3 or 5 seconds".into());
    }
    for key in [
        "capture.save",
        "capture.copy",
        "capture.pointer",
        "capture.mic",
        "capture.system",
        "phone.messages",
        "phone.contacts",
    ] {
        if !get(config, key).is_boolean() {
            problems.push(format!("{key}: expected true or false"));
        }
    }
    for key in [
        "strip.edge",
        "strip.date",
        "strip.names",
        "palette.preview",
        "notifications.schedule",
        "clipboard.keep",
        "clipboard.skip_secrets",
        "sound.over",
        "power.saver_below",
        "power.limit",
        "lock.on_suspend",
        "lock.media",
        "lock.blur",
        "privacy.dot",
        "privacy.names",
        "accessibility.thick_focus",
        "accessibility.solid",
        "accessibility.contrast",
        "palette.learn",
        "palette.web",
        "clipboard.images",
    ] {
        if !get(config, key).is_boolean() {
            problems.push(format!("{key}: expected true or false"));
        }
    }
    if !get(config, "appearance.frost")
        .as_f64()
        .is_some_and(|v| (0.0..=1.0).contains(&v))
    {
        problems.push("appearance.frost: expected a number from 0 to 1".into());
    }
    if !get(config, "appearance.text")
        .as_f64()
        .is_some_and(|v| (0.9..=1.2).contains(&v))
    {
        problems.push("appearance.text: expected a number from 0.9 to 1.2".into());
    }
    const SEGMENTS: &[&str] = &["workspaces", "clock", "status", "unread", "media"];
    if !get(config, "strip.segments")
        .as_array()
        .is_some_and(|items| {
            items
                .iter()
                .all(|i| i.as_str().is_some_and(|s| SEGMENTS.contains(&s)))
        })
    {
        problems.push(format!(
            "strip.segments: expected a list from {}",
            SEGMENTS.join(", ")
        ));
    }
    if !get(config, "clipboard.expire")
        .as_u64()
        .is_some_and(|s| [0, 3600, 86400].contains(&s))
    {
        problems.push("clipboard.expire: expected 3600 or 86400 seconds, or 0 for never".into());
    }
    if !get(config, "palette.rows")
        .as_u64()
        .is_some_and(|n| (4..=12).contains(&n))
    {
        problems.push("palette.rows: expected 4 to 12 results".into());
    }
    if !get(config, "clipboard.max")
        .as_u64()
        .is_some_and(|n| (10..=500).contains(&n))
    {
        problems.push("clipboard.max: expected 10 to 500 items".into());
    }
    if !get(config, "power.warn")
        .as_u64()
        .is_some_and(|n| [10, 15, 20].contains(&n))
    {
        problems.push("power.warn: expected 10, 15 or 20 percent".into());
    }
    if !get(config, "notifications.through")
        .as_array()
        .is_some_and(|items| {
            items.iter().all(|i| {
                i.as_str()
                    .is_some_and(|s| ["critical", "alarms"].contains(&s))
            })
        })
    {
        problems
            .push(r#"notifications.through: expected a list from "critical" and "alarms""#.into());
    }
    for key in ["nightlight.from", "nightlight.to"] {
        if !get(config, key).as_str().is_some_and(clock_time) {
            problems.push(format!(r#"{key}: expected a time like "19:30""#));
        }
    }
    if !get(config, "nightlight.warmth")
        .as_u64()
        .is_some_and(|k| (1700..=6500).contains(&k) && k % 100 == 0)
    {
        problems.push("nightlight.warmth: expected 1700 to 6500 kelvin, in steps of 100".into());
    }
    if !get(config, "nightlight.tint")
        .as_f64()
        .is_some_and(|v| (0.2..=1.0).contains(&v))
    {
        problems.push("nightlight.tint: expected 0.2 to 1".into());
    }
    if !get(config, "sound.enabled").is_boolean() {
        problems.push("sound.enabled: expected true or false".into());
    }
    if !get(config, "sound.volume")
        .as_f64()
        .is_some_and(|v| (0.0..=1.0).contains(&v))
    {
        problems.push("sound.volume: expected a number from 0 to 1, of the system volume".into());
    }
    if !get(config, "sound.off")
        .as_array()
        .is_some_and(|names| names.iter().all(Value::is_string))
    {
        problems.push(r#"sound.off: expected a list of sound names, like ["device-added"]"#.into());
    }
    if !get(config, "translate.url").is_string() {
        problems.push(
            r#"translate.url: expected a server address like "https://tools.lan", or "" for none"#
                .into(),
        );
    }
    if !get(config, "define.dictionaries")
        .as_array()
        .is_some_and(|items| {
            items
                .iter()
                .all(|i| i.as_str().is_some_and(dictionary_name))
        })
    {
        problems.push(r#"define.dictionaries: expected FreeDict names like "ita-eng" or WikDict ones like "wikdict:fr-en""#.into());
    }
    if !get(config, "characters.tips").is_boolean() {
        problems.push("characters.tips: expected true or false".into());
    }
    for (key, example) in [
        ("characters.languages", r#"["en", "it"]"#),
        ("characters.favourites", r#"["—", "→"]"#),
    ] {
        if !get(config, key)
            .as_array()
            .is_some_and(|items| items.iter().all(Value::is_string))
        {
            problems.push(format!("{key}: expected a list like {example}"));
        }
    }
    const CONTROLS: &[&str] = &[
        "wifi",
        "bt",
        "dnd",
        "power",
        "espresso",
        "night",
        "volume",
        "mic",
        "brightness",
        "media",
    ];
    for key in ["control.order", "control.hidden"] {
        if !get(config, key).as_array().is_some_and(|items| {
            items
                .iter()
                .all(|i| i.as_str().is_some_and(|s| CONTROLS.contains(&s)))
        }) {
            problems.push(format!(
                "{key}: expected a list of the control center's rows, from {}",
                CONTROLS.join(", ")
            ));
        }
    }
    if !get(config, "palette.off")
        .as_array()
        .is_some_and(|items| items.iter().all(Value::is_string))
    {
        problems.push(r#"palette.off: expected a list of built-in providers, like ["cb"]"#.into());
    }
    let shown = get(config, "strip.tray.shown");
    if !(shown.is_null()
        || shown
            .as_array()
            .is_some_and(|items| items.iter().all(Value::is_string)))
    {
        problems.push("strip.tray.shown: expected a list of tray item ids".into());
    }
    if let Some(keys) = config["keys"].as_object() {
        for (id, combo) in keys {
            let known = crate::keys::KEYS.iter().any(|k| k.id == id);
            if !known
                || !combo
                    .as_str()
                    .is_some_and(|c| c.is_empty() || crate::keys::valid(c))
            {
                problems.push(format!(
                    r#"keys.{id}: expected keys like "Mod+Shift+K", or "" for none"#
                ));
            }
        }
    }
    problems
}

fn get<'a>(config: &'a Value, key: &str) -> &'a Value {
    key.split('.').fold(config, |v, k| &v[k])
}

/// `"a", "b" or "c"`
pub(crate) fn one_of(choices: &[&str]) -> String {
    let quoted: Vec<String> = choices.iter().map(|c| format!("\"{c}\"")).collect();
    let (last, rest) = quoted.split_last().expect("choices are never empty");
    format!("{} or {last}", rest.join(", "))
}

/// "HH:MM", 24 hours.
fn clock_time(s: &str) -> bool {
    s.split_once(':').is_some_and(|(h, m)| {
        h.len() == 2
            && m.len() == 2
            && h.parse::<u32>().is_ok_and(|h| h < 24)
            && m.parse::<u32>().is_ok_and(|m| m < 60)
    })
}

fn is_hex(s: &str) -> bool {
    s.len() == 7 && s.starts_with('#') && s[1..].chars().all(|c| c.is_ascii_hexdigit())
}

fn to_toml(value: &Value) -> Option<toml_edit::Value> {
    match value {
        Value::String(s) => Some(s.as_str().into()),
        Value::Bool(b) => Some((*b).into()),
        Value::Number(n) => n
            .as_i64()
            .map(Into::into)
            .or_else(|| n.as_f64().map(Into::into)),
        Value::Array(items) => items
            .iter()
            .map(to_toml)
            .collect::<Option<toml_edit::Array>>()
            .map(Into::into),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn dictionaries_must_be_freedict_names() {
        let ok = |names: &str| load(&format!("[define]\ndictionaries = {names}\n")).is_ok();
        assert!(ok(r#"["ita-eng", "wikdict:fr-en"]"#));
        assert!(!ok(r#"["it-en"]"#));
        assert!(!ok(r#"["wikdict:fra-eng"]"#));
        assert!(!ok(r#"["ita-eng-x"]"#));
        assert!(!ok(r#"[3]"#));
    }

    #[test]
    fn new_keys_reject_bad_values() {
        for bad in [
            "[region]\nclock = \"13\"\n",
            "[palette]\nrows = 20\n",
            "[nightlight]\nfrom = \"7pm\"\n",
            "[power]\nwarn = 12\n",
            "[clipboard]\nmax = 5\n",
            "[notifications]\nthrough = [\"all\"]\n",
            "[nightlight]\nwarmth = 4050\n",
            "[nightlight]\ntint = 0.1\n",
            "[nightlight]\nschedule = \"never\"\n",
            "[appearance]\ntext = 2\n",
            "[appearance]\nfrost = 1.5\n",
            "[appearance]\ncorners = \"sharp\"\n",
            "[strip]\nsegments = [\"clock\", \"agents\"]\n",
            "[clipboard]\nexpire = 5\n",
            "[palette]\nmatching = \"close\"\n",
        ] {
            assert!(load(bad).is_err(), "{bad}");
        }
        assert!(load("[region]\nclock = \"12\"\n[palette]\nrows = 12\n").is_ok());
        assert!(load("[nightlight]\nschedule = \"always\"\ntint = 0.35\n").is_ok());
    }

    #[test]
    fn empty_file_gives_the_defaults() {
        assert_eq!(load("").unwrap()["appearance"]["skin"], "calm");
    }

    #[test]
    fn user_values_override_and_keep_the_other_defaults() {
        let c = load("[appearance]\nskin = \"glass\"\n").unwrap();
        assert_eq!(c["appearance"]["skin"], "glass");
        assert_eq!(c["appearance"]["theme"], "auto");
    }

    #[test]
    fn a_bad_value_rejects_the_whole_file() {
        let problems = load("[appearance]\nskin = \"glass\"\nmotion = \"fast\"\n").unwrap_err();
        assert_eq!(
            problems,
            vec![r#"appearance.motion: expected "full", "reduced" or "off""#]
        );
    }

    #[test]
    fn tray_shown_is_unset_by_default_and_may_be_empty() {
        assert!(load("").unwrap()["strip"]["tray"]["shown"].is_null());
        assert_eq!(
            load("[strip.tray]\nshown = []\n").unwrap()["strip"]["tray"]["shown"],
            json!([])
        );
        assert_eq!(
            load("[strip.tray]\nshown = [1]\n").unwrap_err(),
            vec!["strip.tray.shown: expected a list of tray item ids"]
        );
    }

    #[test]
    fn espresso_lock_is_on_by_default_and_must_be_a_bool() {
        assert_eq!(load("").unwrap()["espresso"]["lock"], true);
        assert_eq!(
            load("[espresso]\nlock = \"no\"\n").unwrap_err(),
            vec!["espresso.lock: expected true or false"]
        );
    }

    #[test]
    fn set_keeps_comments_and_order() {
        let before = "# mine\n[appearance]\ntheme = \"auto\" # 07:00 / 19:30\nskin = \"calm\"\n";
        let after = set(before, "appearance.theme", &json!("dark")).unwrap();
        assert_eq!(
            after,
            "# mine\n[appearance]\ntheme = \"dark\" # 07:00 / 19:30\nskin = \"calm\"\n"
        );
    }

    #[test]
    fn set_keeps_a_comment_only_file_s_comments_on_top() {
        let after = set("# mine\n# two\n", "appearance.theme", &json!("dark")).unwrap();
        assert_eq!(after, "# mine\n# two\n[appearance]\ntheme = \"dark\"\n");
    }

    #[test]
    fn set_creates_the_section() {
        let after = set("", "appearance.accent", &json!("#9DB4FF")).unwrap();
        assert_eq!(load(&after).unwrap()["appearance"]["accent"], "#9DB4FF");
    }

    #[test]
    fn set_writes_a_list() {
        let after = set("", "strip.tray.shown", &json!(["syncthing", "nextcloud"])).unwrap();
        assert_eq!(
            load(&after).unwrap()["strip"]["tray"]["shown"],
            json!(["syncthing", "nextcloud"])
        );
    }

    #[test]
    fn changed_names_each_setting_once_and_ignores_comments() {
        let old = "[appearance]\naccent = \"#9DB4FF\"\n[idle]\nlock = 300\n";
        let new = "# mine\n[appearance]\naccent = \"#7FD1C7\"\nskin = \"glass\"\n[idle]\nlock = 300\n[sound]\nenabled = false\n";
        assert_eq!(
            changed(old, new).unwrap(),
            ["accent", "skin", "sound enabled"]
        );
        assert_eq!(changed(old, old).unwrap(), Vec::<String>::new());
        assert!(changed("[", new).is_none());
    }

    #[test]
    fn unset_falls_back_to_the_default_and_keeps_comments() {
        let before = "# mine\n[appearance]\nskin = \"glass\"\ntheme = \"dark\"\n";
        let after = unset(before, "appearance.skin").unwrap();
        assert_eq!(after, "# mine\n[appearance]\ntheme = \"dark\"\n");
        assert_eq!(load(&after).unwrap()["appearance"]["skin"], "calm");
        assert_eq!(unset("", "appearance.skin").unwrap(), "");
        let only = "[appearance]\nskin = \"glass\"\n\n[idle]\nlock = 60\n";
        assert_eq!(
            unset(only, "idle.lock").unwrap(),
            "[appearance]\nskin = \"glass\"\n"
        );
    }

    #[test]
    fn a_setting_s_line_is_found_inside_its_section() {
        let user = "# mine\n[appearance]\nskin = \"glass\"\n\n[strip]\nmode = \"always\"\n";
        assert_eq!(line_of(user, "strip.mode"), Some(6));
        assert_eq!(line_of(user, "appearance.theme"), None);
    }

    #[test]
    fn set_refuses_a_bad_value_and_changes_nothing() {
        assert!(set("", "appearance.accent", &json!("blue")).is_err());
    }

    #[test]
    fn keys_table_rejects_unknown_ids_and_bad_combos() {
        assert!(load("[keys]\npalette = \"Ctrl+Alt+K\"\ndnd = \"\"\n").is_ok());
        assert!(load("[keys]\npalette = \"K\"\n").is_err());
        assert!(load("[keys]\nnope = \"Mod+K\"\n").is_err());
        assert!(load("[keys]\npalette = 3\n").is_err());
    }
}
