//! Undo for the whole shell (board Interaction-map): mod+z undoes the last thing the shell
//! did through pocod, mod+shift+z does it again. The last 20 actions, for 30 minutes.

use crate::{Shared, controls};
use pocod::config;
use serde_json::{Value, json};

const KEEP: usize = 20;
const FRESH_S: u64 = 30 * 60;

pub struct Step {
    pub icon: &'static str,
    pub label: String,
    pub source: &'static str,
    pub time: u64,
    /// The requests that put it back.
    pub undo: Vec<Value>,
    /// What the strip says once it's back.
    pub undone: String,
    /// The original request, run again by redo.
    pub redo: Value,
}

#[derive(Default)]
pub struct History {
    pub done: Vec<Step>,
    pub undone: Vec<Step>,
}

fn on_off(on: bool) -> &'static str {
    if on { "on" } else { "off" }
}

/// What undoing `req` takes, worked out before it runs; None when it can't be undone.
pub async fn before(req: &Value, state: &Shared) -> Option<Step> {
    let op = req["op"].as_str()?;
    if req["replay"] == true {
        return None;
    }
    let step = |icon, label: String, source, undo: Vec<Value>, undone: String| Step {
        icon,
        label,
        source,
        time: crate::now(),
        undo,
        undone,
        redo: req.clone(),
    };
    let on = req["on"].as_bool().unwrap_or(true);
    let st = state.lock().await;
    Some(match op {
        "config.set" | "config.unset" => {
            let key = req["key"].as_str()?;
            let user = std::fs::read_to_string(&st.config_path).unwrap_or_default();
            let back = match config::user_value(&user, key) {
                Some(v) => json!({ "op": "config.set", "key": key, "value": v }),
                None => json!({ "op": "config.unset", "key": key }),
            };
            let name = config::short(key);
            step(
                "sliders",
                format!("Changed the {name}"),
                "Settings",
                vec![back],
                format!("Put the {name} back"),
            )
        }
        "niri.set" => {
            let key = req["key"].as_str()?;
            let back =
                json!({ "op": "niri.set", "key": key, "value": crate::niri_config::values()[key] });
            let name = config::short(key);
            step(
                "sliders",
                format!("Changed the {name}"),
                "Settings",
                vec![back],
                format!("Put the {name} back"),
            )
        }
        "niri.workspace" => step(
            "region",
            "Changed the workspaces".into(),
            "Settings",
            crate::niri_config::workspace_undo(req, &crate::niri_config::values())?,
            "The workspaces are back".into(),
        ),
        "displays.set" | "displays.keep" => {
            let undo = crate::displays::undo(req, &st)?;
            let mut step = step(
                "monitor",
                "Changed a display".into(),
                "Settings",
                undo,
                "The display is back".into(),
            );
            if op == "displays.keep" {
                step.redo = crate::displays::redo(&st)?;
            }
            step
        }
        "keys.set" | "niri.bind" => {
            let undo = crate::keys::undo(req, &st.config)?;
            let what = if op == "keys.set" {
                "Changed a shortcut"
            } else if req["new"] == "" {
                "Removed a niri shortcut"
            } else {
                "Changed a niri shortcut"
            };
            step(
                "key",
                what.into(),
                "Settings",
                undo,
                "The shortcut is back".into(),
            )
        }
        "apps.set" => {
            let row = req["row"].as_str()?;
            let old = crate::apps::current(row)?;
            step(
                "cube",
                format!("Changed the default {}", row.to_lowercase()),
                "Settings",
                vec![json!({ "op": "apps.set", "row": row, "app": old })],
                format!("The default {} is back", row.to_lowercase()),
            )
        }
        "dnd.set" | "dnd.toggle" => {
            let now = if op == "dnd.toggle" { !st.dnd } else { on };
            step(
                "moon",
                format!("Turned do not disturb {}", on_off(now)),
                "Control center",
                vec![json!({ "op": "dnd.set", "on": st.dnd })],
                format!("Do not disturb is {} again", on_off(st.dnd)),
            )
        }
        "capture.delete" => {
            let path = req["path"].as_str()?;
            let from = crate::capture::trashed(std::path::Path::new(path));
            step(
                "trash",
                "Deleted the screenshot".into(),
                "Screenshot",
                vec![json!({ "op": "capture.restore", "path": path, "from": from })],
                "The screenshot is back".into(),
            )
        }
        "wifi.enable" => step(
            "wifi",
            format!("Turned Wi-Fi {}", on_off(on)),
            "Control center",
            vec![json!({ "op": "wifi.enable", "on": !on })],
            format!("Wi-Fi is {} again", on_off(!on)),
        ),
        "wifi.autojoin" => {
            let ssid = req["ssid"].as_str()?;
            step(
                "wifi",
                format!("Turned joining {ssid} automatically {}", on_off(on)),
                "Settings",
                vec![json!({ "op": "wifi.autojoin", "ssid": ssid, "on": !on })],
                format!("Joining {ssid} automatically is {} again", on_off(!on)),
            )
        }
        "bt.power" => step(
            "bluetooth",
            format!("Turned Bluetooth {}", on_off(on)),
            "Control center",
            vec![json!({ "op": "bt.power", "adapter": req["adapter"], "on": !on })],
            format!("Bluetooth is {} again", on_off(!on)),
        ),
        "nightlight.set" | "nightlight.toggle" => {
            let was = controls::event(&st)["nightlight"] == true;
            let now = if op == "nightlight.toggle" { !was } else { on };
            step(
                "moon",
                format!("Turned night light {}", on_off(now)),
                "Control center",
                vec![json!({ "op": "nightlight.set", "on": was })],
                format!("Night light is {} again", on_off(was)),
            )
        }
        "espresso.set" | "espresso.toggle" => {
            let was = controls::event(&st)["espresso"].clone();
            step(
                "espresso",
                "Changed Espresso".into(),
                "Control center",
                vec![json!({ "op": "espresso.set", "mode": was["mode"], "until": was["until"] })],
                "Espresso is back as it was".into(),
            )
        }
        "notif.remove" | "notif.clear" => {
            let gone: Vec<Value> = st
                .notifications
                .items
                .iter()
                .filter(|n| op == "notif.clear" || Some(u64::from(n.id)) == req["n"].as_u64())
                .map(|n| json!(n))
                .collect();
            if gone.is_empty() {
                return None;
            }
            let what = if gone.len() == 1 {
                "a notification".to_string()
            } else {
                format!("{} notifications", gone.len())
            };
            let back = if gone.len() == 1 {
                "1 notification".to_string()
            } else {
                what.clone()
            };
            step(
                "bell",
                format!("Dismissed {what}"),
                "Notifications",
                vec![json!({ "op": "notif.restore", "items": gone })],
                format!("Brought back {back}"),
            )
        }
        _ if op.starts_with("providers.") => {
            let (label, undo) = crate::providers::before(req)?;
            step(
                "grid",
                label,
                "Providers",
                undo,
                "The provider is back as it was".into(),
            )
        }
        _ => return None,
    })
}

impl History {
    /// Keeps a step that ran; a new action (not a redo) forgets what was undone.
    pub fn record(&mut self, step: Step) {
        if step.redo["redo"] != true {
            self.undone.clear();
        }
        self.done.push(step);
        let excess = self.done.len().saturating_sub(KEEP);
        self.done.drain(..excess);
    }

    /// The newest step still young enough to undo.
    pub fn take(&mut self, now: u64) -> Option<Step> {
        self.done.retain(|s| now.saturating_sub(s.time) <= FRESH_S);
        self.done.pop()
    }

    pub fn list(&self, now: u64) -> Value {
        let items: Vec<Value> = self
            .done
            .iter()
            .rev()
            .filter(|s| now.saturating_sub(s.time) <= FRESH_S)
            .map(
                |s| json!({ "icon": s.icon, "label": s.label, "source": s.source, "time": s.time }),
            )
            .collect();
        json!({ "items": items })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn step(time: u64, redo: bool) -> Step {
        Step {
            icon: "x",
            label: String::new(),
            source: "",
            time,
            undo: vec![],
            undone: String::new(),
            redo: json!({ "redo": redo }),
        }
    }

    #[test]
    fn keeps_twenty_steps_and_forgets_redo_on_a_new_action() {
        let mut h = History::default();
        for t in 0..25 {
            h.record(step(t, false));
        }
        assert_eq!(h.done.len(), 20);
        h.undone.push(step(30, false));
        h.record(step(31, true));
        assert_eq!(h.undone.len(), 1);
        h.record(step(32, false));
        assert!(h.undone.is_empty());
    }

    #[test]
    fn steps_older_than_thirty_minutes_cannot_be_undone() {
        let mut h = History::default();
        h.record(step(0, false));
        assert!(h.take(FRESH_S + 1).is_none());
        h.record(step(100, false));
        assert!(h.take(200).is_some());
    }
}
