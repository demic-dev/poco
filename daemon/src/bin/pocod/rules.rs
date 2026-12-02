//! ~/.config/poco/rules.toml (board HCustomize): when this, then that. A rule's appearance
//! and strip settings lay over config.toml while it holds, so they go back by themselves;
//! do not disturb and night light are set when it starts holding and put back when it stops;
//! `espresso = "off"` turns Espresso off once.

use crate::{Events, Shared, State};
use chrono::{Datelike, Timelike};
use serde_json::{Value, json};
use std::time::Duration;

/// How often the conditions are looked at again (and the file read again).
const TICK: Duration = Duration::from_secs(10);

/// `then` keys that lay over config.toml.
const OVERLAY: &[(&str, &str)] = &[
    ("theme", "appearance.theme"),
    ("skin", "appearance.skin"),
    ("accent", "appearance.accent"),
    ("motion", "appearance.motion"),
    ("strip", "strip.mode"),
];
const WHEN: &[&str] = &[
    "battery", "charging", "wifi", "output", "days", "after", "before",
];
const THEN: &[&str] = &[
    "theme",
    "skin",
    "accent",
    "motion",
    "strip",
    "dnd",
    "nightlight",
    "espresso",
];
const DAYS: [&str; 7] = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"];

#[derive(Default)]
pub struct Rules {
    pub items: Vec<Value>,
    pub problems: Vec<String>,
    active: Vec<bool>,
    /// What do not disturb and night light were before a rule set them.
    before: Vec<(String, Value)>,
}

/// What the conditions are tested against.
pub struct Facts {
    pub charge: Option<u32>,
    pub plugged: bool,
    pub wifi: String,
    pub outputs: Vec<String>,
    /// 0 is Monday.
    pub weekday: usize,
    pub minute: u32,
}

fn path() -> Option<std::path::PathBuf> {
    pocod::providers::dir().map(|d| d.with_file_name("rules.toml"))
}

pub fn parse(text: &str) -> Result<Vec<Value>, Vec<String>> {
    let doc: Value = toml_edit::de::from_str(text).map_err(|e| vec![e.to_string()])?;
    let rules = doc["rule"].as_array().cloned().unwrap_or_default();
    let mut problems = Vec::new();
    for (i, r) in rules.iter().enumerate() {
        let name = r["name"]
            .as_str()
            .map_or(format!("rule {}", i + 1), String::from);
        for (part, known) in [("when", WHEN), ("then", THEN)] {
            match r[part].as_object() {
                Some(o) => {
                    for k in o.keys().filter(|k| !known.contains(&k.as_str())) {
                        problems.push(format!("{name}: {part}.{k} isn't something a rule knows"));
                    }
                }
                None => problems.push(format!("{name}: expected {part} = {{ … }}")),
            }
        }
        for k in ["after", "before"] {
            if let Some(t) = r["when"].get(k)
                && t.as_str().and_then(minute_of).is_none()
            {
                problems.push(format!("{name}: when.{k}: expected a time like \"10:00\""));
            }
        }
    }
    if problems.is_empty() {
        Ok(rules)
    } else {
        Err(problems)
    }
}

fn minute_of(t: &str) -> Option<u32> {
    let (h, m) = t.split_once(':')?;
    let (h, m): (u32, u32) = (h.parse().ok()?, m.parse().ok()?);
    (h < 24 && m < 60).then_some(h * 60 + m)
}

/// "mon-fri", "sat,sun" or "wed".
fn on_day(spec: &str, weekday: usize) -> bool {
    let at = |d: &str| DAYS.iter().position(|x| *x == d.trim());
    spec.split(',').any(|part| match part.split_once('-') {
        Some((a, b)) => match (at(a), at(b)) {
            (Some(a), Some(b)) if a <= b => (a..=b).contains(&weekday),
            (Some(a), Some(b)) => weekday >= a || weekday <= b,
            _ => false,
        },
        None => at(part) == Some(weekday),
    })
}

/// "< 20%", "> 80%" or a number (at most that).
fn battery_is(spec: &Value, charge: Option<u32>) -> bool {
    let Some(c) = charge else { return false };
    if let Some(n) = spec.as_u64() {
        return u64::from(c) <= n;
    }
    let s = spec.as_str().unwrap_or_default().replace(['%', ' '], "");
    let num = |t: &str| t.parse::<u32>().ok();
    match (s.strip_prefix('<'), s.strip_prefix('>')) {
        (Some(n), _) => num(n).is_some_and(|n| c < n),
        (_, Some(n)) => num(n).is_some_and(|n| c > n),
        _ => num(&s).is_some_and(|n| c <= n),
    }
}

pub fn holds(when: &Value, f: &Facts) -> bool {
    let Some(w) = when.as_object() else {
        return false;
    };
    w.iter().all(|(k, v)| match k.as_str() {
        "battery" => battery_is(v, f.charge),
        "charging" => v.as_bool() == Some(f.plugged),
        "wifi" => v.as_str() == Some(f.wifi.as_str()),
        "output" => v
            .as_str()
            .is_some_and(|o| f.outputs.iter().any(|x| x.contains(o))),
        "days" => v.as_str().is_some_and(|d| on_day(d, f.weekday)),
        "after" | "before" => {
            let (a, b) = (
                w.get("after")
                    .and_then(Value::as_str)
                    .and_then(minute_of)
                    .unwrap_or(0),
                w.get("before")
                    .and_then(Value::as_str)
                    .and_then(minute_of)
                    .unwrap_or(24 * 60),
            );
            if a <= b {
                (a..b).contains(&f.minute)
            } else {
                f.minute >= a || f.minute < b
            }
        }
        _ => false,
    })
}

/// Lays the settings of every rule that holds over `config`, later rules last.
pub fn overlay(config: &mut Value, rules: &Rules) {
    for (r, _) in rules.items.iter().zip(&rules.active).filter(|(_, on)| **on) {
        for (k, key) in OVERLAY {
            if let Some(v) = r["then"].get(*k) {
                let (section, name) = key.split_once('.').expect("section.key");
                config[section][name] = v.clone();
            }
        }
    }
}

/// A condition or an outcome in words, for Settings.
fn words(o: &Value) -> String {
    o.as_object()
        .into_iter()
        .flatten()
        .map(|(k, v)| match v {
            Value::String(s) => format!("{k} {s}"),
            Value::Bool(true) => k.clone(),
            Value::Bool(false) => format!("no {k}"),
            v => format!("{k} {v}"),
        })
        .collect::<Vec<_>>()
        .join(", ")
}

pub fn event(st: &State) -> Value {
    let items: Vec<Value> = st
        .rules
        .items
        .iter()
        .zip(st.rules.active.iter().chain(std::iter::repeat(&false)))
        .map(|(r, on)| json!({ "name": r["name"], "when": words(&r["when"]), "then": words(&r["then"]), "active": on }))
        .collect();
    json!({ "event": "rules", "items": items, "problems": st.rules.problems })
}

async fn facts(state: &Shared) -> Facts {
    let (charge, plugged) = crate::system::power();
    let st = state.lock().await;
    let wifi = crate::edge::connection(&st).await.unwrap_or_default();
    let now = chrono::Local::now();
    Facts {
        charge,
        plugged,
        wifi,
        outputs: st
            .niri
            .outputs
            .iter()
            .map(|(k, v)| format!("{k} {v}"))
            .collect(),
        weekday: now.weekday().num_days_from_monday() as usize,
        minute: now.hour() * 60 + now.minute(),
    }
}

pub async fn watch(state: Shared, events: Events) {
    let Some(file) = path() else { return };
    loop {
        let text = std::fs::read_to_string(&file).unwrap_or_default();
        let (items, problems) = match parse(&text) {
            Ok(items) => (items, Vec::new()),
            Err(p) => (Vec::new(), p),
        };
        let f = facts(&state).await;
        let active: Vec<bool> = items.iter().map(|r| holds(&r["when"], &f)).collect();
        let (changed, edges) = {
            let mut st = state.lock().await;
            let r = &mut st.rules;
            let changed = r.items != items || r.active != active || r.problems != problems;
            let mut edges = Vec::new();
            for (i, rule) in items.iter().enumerate() {
                let was = r.items.get(i) == Some(rule) && r.active.get(i) == Some(&true);
                if active[i] != was {
                    edges.push((rule.clone(), active[i]));
                }
            }
            r.items = items;
            r.active = active;
            r.problems = problems;
            (changed, edges)
        };
        for (rule, on) in edges {
            act(&rule["then"], on, &state, &events).await;
        }
        if changed {
            crate::reload(&state, &events).await;
            let _ = events.send(event(&*state.lock().await).to_string());
        }
        tokio::time::sleep(TICK).await;
    }
}

/// A rule starts or stops holding: set do not disturb, night light and Espresso, and put the
/// first two back when it stops.
async fn act(then: &Value, on: bool, state: &Shared, events: &Events) {
    let out = tokio::sync::mpsc::unbounded_channel().0;
    for key in ["dnd", "nightlight"] {
        let Some(want) = then[key].as_bool() else {
            continue;
        };
        let op = if key == "dnd" {
            "dnd.set"
        } else {
            "nightlight.set"
        };
        let value = if on {
            let was = {
                let st = state.lock().await;
                if key == "dnd" {
                    st.dnd
                } else {
                    crate::controls::event(&st)["nightlight"] == true
                }
            };
            state
                .lock()
                .await
                .rules
                .before
                .push((key.into(), json!(was)));
            want
        } else {
            let mut st = state.lock().await;
            let at = st.rules.before.iter().rposition(|(k, _)| k == key);
            match at.map(|i| st.rules.before.remove(i).1) {
                Some(v) => v.as_bool().unwrap_or(false),
                None => continue,
            }
        };
        Box::pin(crate::handle(
            json!({ "op": op, "on": value, "replay": true }),
            state,
            events,
            &out,
        ))
        .await;
    }
    if on && then["espresso"] == "off" {
        Box::pin(crate::handle(
            json!({ "op": "espresso.set", "mode": 0, "until": "forever", "replay": true }),
            state,
            events,
            &out,
        ))
        .await;
    }
}

/// What a new rules.toml starts with.
const EXAMPLE: &str = r#"# When this, then that (Settings › Rules). Every condition must hold.
# when: battery ("< 20%"), charging, wifi (a network's name), output (a monitor's name),
#       days ("mon-fri"), after and before ("10:00")
# then: theme, skin, accent, motion, strip, dnd, nightlight, espresso ("off")

# [[rule]]
# name = "low battery"
# when = { battery = "< 20%", charging = false }
# then = { motion = "reduced", espresso = "off" }
"#;

/// `rules.edit` opens rules.toml, writing the example first when there is none.
pub async fn handle(op: &str) -> Option<Value> {
    if op != "rules.edit" {
        return None;
    }
    let Some(file) = path() else {
        return Some(json!({ "error": "HOME is not set" }));
    };
    if !file.exists()
        && let Err(e) = std::fs::write(&file, EXAMPLE)
    {
        return Some(json!({ "error": format!("{}: {e}", file.display()) }));
    }
    Some(
        match crate::run::launch(&["xdg-open".into(), file.to_string_lossy().into_owned()]).await {
            Ok(()) => json!({ "ok": true }),
            Err(e) => json!({ "error": e }),
        },
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn facts() -> Facts {
        Facts {
            charge: Some(15),
            plugged: false,
            wifi: "SBB-FREE".into(),
            outputs: vec!["DP-1 Dell Inc. DELL U2723".into()],
            weekday: 1,
            minute: 8 * 60 + 30,
        }
    }

    #[test]
    fn a_rule_holds_only_when_every_condition_does() {
        let f = facts();
        assert!(holds(&json!({ "battery": "< 20%", "charging": false }), &f));
        assert!(holds(
            &json!({ "wifi": "SBB-FREE", "days": "mon-fri", "before": "10:00" }),
            &f
        ));
        assert!(!holds(
            &json!({ "wifi": "SBB-FREE", "days": "sat,sun" }),
            &f
        ));
        assert!(holds(&json!({ "output": "DELL U2723" }), &f));
        assert!(!holds(&json!({ "after": "19:30" }), &f));
        assert!(holds(&json!({ "after": "22:00", "before": "09:00" }), &f));
    }

    #[test]
    fn a_rule_s_settings_lay_over_the_config() {
        let rules = Rules {
            items: vec![json!({ "then": { "motion": "reduced", "dnd": true } })],
            active: vec![true],
            ..Default::default()
        };
        let mut config = json!({ "appearance": { "motion": "full" }, "strip": {} });
        overlay(&mut config, &rules);
        assert_eq!(config["appearance"]["motion"], "reduced");
    }

    #[test]
    fn the_example_file_parses_to_no_rules() {
        assert_eq!(parse(EXAMPLE).unwrap(), Vec::<Value>::new());
    }

    #[test]
    fn an_unknown_key_or_time_is_a_problem() {
        let problems = parse("[[rule]]\nname = \"x\"\nwhen = { moon = true, after = \"25:00\" }\nthen = { dnd = true }\n").unwrap_err();
        assert_eq!(problems.len(), 2, "{problems:?}");
        assert!(
            parse("[[rule]]\nwhen = { battery = \"< 20%\" }\nthen = { motion = \"reduced\" }\n")
                .is_ok()
        );
    }
}
