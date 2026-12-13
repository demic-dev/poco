//! Settings › Shortcuts: poco's keys (config.toml's `[keys]`, rendered into poco.kdl by
//! `apply`) and the binds of niri's own config.kdl, listed together so a clash shows.

use crate::{Events, Shared, niri_config, reload};
use pocod::{
    config,
    keys::{self, KEYS, Key},
};
use serde_json::{Value, json};

/// The other poco key that has `combo`, if any.
fn holder(config: &Value, combo: &str, except: &str) -> Option<&'static Key> {
    let wanted = keys::normalize(combo);
    KEYS.iter().find(|k| {
        k.id != except
            && keys::combo(&config["keys"], k).is_some_and(|c| keys::normalize(&c) == wanted)
    })
}

fn poco_clash(label: &str, id: &str) -> Value {
    json!({ "kind": "poco", "id": id, "label": label })
}

fn list(config: &Value) -> Value {
    let binds = niri_config::binds();
    let niri_with = |combo: &str| {
        let wanted = keys::normalize(combo);
        binds.iter().find(|b| keys::normalize(&b.combo) == wanted)
    };
    let poco: Vec<Value> = KEYS
        .iter()
        .map(|k| {
            let combo = keys::combo(&config["keys"], k).unwrap_or_default();
            let clash = if combo.is_empty() {
                Value::Null
            } else if let Some(other) = holder(config, &combo, k.id) {
                poco_clash(other.label, other.id)
            } else if let Some(b) = niri_with(&combo) {
                json!({ "kind": "niri", "action": b.action })
            } else {
                Value::Null
            };
            json!({
                "id": k.id,
                "label": k.label,
                "combo": combo,
                "keys": if combo.is_empty() { String::new() } else { keys::display(&combo) },
                "default": keys::display(k.combo),
                "clash": clash,
            })
        })
        .collect();
    let niri: Vec<Value> = binds
        .iter()
        .map(|b| {
            let wanted = keys::normalize(&b.combo);
            let clash = if let Some(k) = KEYS.iter().find(|k| {
                keys::combo(&config["keys"], k).is_some_and(|c| keys::normalize(&c) == wanted)
            }) {
                poco_clash(k.label, k.id)
            } else if let Some(other) = binds
                .iter()
                .find(|o| o.line != b.line && keys::normalize(&o.combo) == wanted)
            {
                json!({ "kind": "niri", "action": other.action })
            } else {
                Value::Null
            };
            json!({
                "combo": b.combo,
                "keys": keys::display(&b.combo),
                "action": b.action,
                "clash": clash,
            })
        })
        .collect();
    json!({ "poco": poco, "niri": niri })
}

/// Writes `id = combo` into the user's config.toml text; the default itself removes the line.
fn put(text: &str, key: &Key, combo: &str) -> Result<String, Vec<String>> {
    let name = format!("keys.{}", key.id);
    if keys::normalize(combo) == keys::normalize(key.combo) {
        return config::unset(text, &name);
    }
    config::edit(text, &name, &json!(combo))
}

async fn set(req: &Value, state: &Shared, events: &Events) -> Value {
    if crate::safe() {
        return json!({ "error": "Safe start: settings aren't saved until you log in again" });
    }
    let (Some(id), Some(combo)) = (req["key"].as_str(), req["combo"].as_str()) else {
        return json!({ "error": "keys.set needs a key and a combo" });
    };
    let Some(key) = KEYS.iter().find(|k| k.id == id) else {
        return json!({ "error": format!("{id}: unknown shortcut") });
    };
    let (path, current) = {
        let st = state.lock().await;
        (st.config_path.clone(), st.config.clone())
    };
    let mut changes = vec![(key, combo)];
    if !combo.is_empty()
        && let Some(other) = holder(&current, combo, id)
    {
        if req["take"] != true {
            return json!({ "error": format!("“{}” has these keys already", other.label) });
        }
        changes.push((other, ""));
    }
    let written = crate::read(&path)
        .map_err(|e| vec![e])
        .and_then(|text| {
            changes
                .iter()
                .try_fold(text, |text, (key, combo)| put(&text, key, combo))
        })
        .and_then(|text| config::load(&text).map(|_| text))
        .and_then(|text| {
            std::fs::write(&path, text).map_err(|e| vec![format!("{}: {e}", path.display())])
        });
    match written {
        Ok(()) => {
            reload(state, events).await;
            json!({ "ok": true })
        }
        Err(problems) => json!({ "error": problems.join("; "), "problems": problems }),
    }
}

/// The requests that put back what `keys.set` or `niri.bind` is about to change.
pub fn undo(req: &Value, config: &Value) -> Option<Vec<Value>> {
    match req["op"].as_str()? {
        "niri.bind" => {
            let (old, new) = (req["old"].as_str()?, req["new"].as_str()?);
            if new.is_empty() {
                return Some(vec![niri_config::restore_request(old)?]);
            }
            Some(vec![json!({ "op": "niri.bind", "old": new, "new": old })])
        }
        _ => {
            let id = req["key"].as_str()?;
            let combo = req["combo"].as_str()?;
            let key = KEYS.iter().find(|k| k.id == id)?;
            let back = |k: &Key| json!({ "op": "keys.set", "key": k.id, "combo": keys::combo(&config["keys"], k).unwrap_or_default() });
            // The key itself first, so the combo is free when the other one gets it back.
            let mut steps = vec![back(key)];
            if req["take"] == true
                && let Some(other) = holder(config, combo, id)
            {
                steps.push(back(other));
            }
            Some(steps)
        }
    }
}

pub async fn handle(op: &str, req: &Value, state: &Shared, events: &Events) -> Option<Value> {
    Some(match op {
        "keys.list" => list(&state.lock().await.config),
        "keys.set" => set(req, state, events).await,
        "niri.bind" => {
            let (Some(old), Some(new)) = (req["old"].as_str(), req["new"].as_str()) else {
                return Some(json!({ "error": "niri.bind needs old and new" }));
            };
            // Putting a deleted bind back skips the check below: it held those keys beside poco's.
            if old.is_empty() {
                let lines = req["lines"].as_str().unwrap_or_default();
                let after = req["after"].as_str().unwrap_or_default();
                let gap = req["gap"].as_u64().unwrap_or(0) as usize;
                return Some(niri_config::restore(lines, after, gap, events).await);
            }
            if !new.is_empty()
                && let Some(k) = holder(&state.lock().await.config, new, "")
            {
                return Some(
                    json!({ "error": format!("poco binds {new} to “{}” already", k.label) }),
                );
            }
            niri_config::bind(old, new, events).await
        }
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_combo_another_poco_key_has_is_a_clash_whatever_its_spelling() {
        let config = json!({ "keys": { "dnd": "Super+K" } });
        assert_eq!(holder(&config, "Mod+k", "lock").unwrap().id, "dnd");
        assert!(holder(&config, "Mod+J", "lock").is_none());
    }

    #[test]
    fn a_removed_key_holds_no_combo() {
        let config = json!({ "keys": { "palette": "" } });
        assert!(holder(&config, "Mod+Space", "dnd").is_none());
    }

    #[test]
    fn undoing_a_take_gives_both_keys_their_combos_back_in_order() {
        let req = json!({ "op": "keys.set", "key": "dnd", "combo": "Mod+Space", "take": true });
        let steps = undo(&req, &json!({})).unwrap();
        assert_eq!(steps[0]["key"], "dnd");
        assert_eq!(steps[0]["combo"], "Mod+D");
        assert_eq!(steps[1]["key"], "palette");
        assert_eq!(steps[1]["combo"], "Mod+Space");
    }

    #[test]
    fn deleting_a_niri_bind_has_no_undo_but_renaming_one_does() {
        let gone = json!({ "op": "niri.bind", "old": "Mod+T", "new": "" });
        assert!(undo(&gone, &json!({})).is_none());
        let moved = json!({ "op": "niri.bind", "old": "Mod+T", "new": "Mod+K" });
        let back = undo(&moved, &json!({})).unwrap();
        assert_eq!(
            (back[0]["old"].as_str(), back[0]["new"].as_str()),
            (Some("Mod+K"), Some("Mod+T"))
        );
    }
}
