//! The `;` palette's backend (board HEmoji): search, typing the character into the app you
//! were in, recent ones, and the one tip after the third insert.

use crate::{Events, Shared, State, now, post, run};
use pocod::{chars::Table, notifications::Notification, remember};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{collections::HashMap, path::PathBuf, sync::Arc};
use tokio::process::Command;

const RECENT_MAX: usize = 40;
/// The tip comes on this insert of one character in a day.
const TIP_AFTER: u32 = 3;
/// The shell asks only once niri has moved the keyboard to the window behind, yet a key
/// typed at once is lost: in nested niri 26.04 foot got nothing at 0 ms and every character
/// at 50 ms. 150 leaves a margin.
const TYPE_DELAY_MS: &str = "150";

#[derive(Default)]
pub struct Chars {
    table: Option<Arc<Table>>,
    languages: Vec<String>,
    path: PathBuf,
    used: Used,
    /// Why there is no table, which the palette shows in place.
    problem: String,
}

/// ~/.local/state/poco/characters.json: what you insert, for Recent and the tip.
#[derive(Default, Serialize, Deserialize)]
struct Used {
    recent: Vec<String>,
    day: String,
    counts: HashMap<String, u32>,
    tipped: Vec<String>,
}

impl Chars {
    pub fn new(path: PathBuf) -> Self {
        let used = std::fs::read_to_string(&path)
            .ok()
            .and_then(|text| serde_json::from_str(&text).ok())
            .unwrap_or_default();
        Chars {
            path,
            used,
            ..Default::default()
        }
    }

    fn save(&self) {
        let saved = serde_json::to_string(&self.used)
            .map_err(|e| e.to_string())
            .and_then(|text| std::fs::write(&self.path, text).map_err(|e| e.to_string()));
        if let Err(e) = saved {
            eprintln!("pocod: {}: {e}", self.path.display());
        }
    }
}

fn setting<'a>(st: &'a State, key: &str) -> &'a Value {
    &st.config["characters"][key]
}

/// Builds the table again when the languages change, and the first time.
pub async fn refresh(state: Shared) {
    let languages: Vec<String> = {
        let st = state.lock().await;
        serde_json::from_value(setting(&st, "languages").clone()).unwrap_or_default()
    };
    if state.lock().await.chars.table.is_some() && state.lock().await.chars.languages == languages {
        return;
    }
    let Some(dir) = std::env::var_os("POCO_CHARS") else {
        return off(&state, "POCO_CHARS is not set".into()).await;
    };
    let xcompose = std::env::var_os("XCOMPOSEFILE")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".XCompose")))
        .and_then(|p| std::fs::read_to_string(p).ok());
    let langs = languages.clone();
    let built =
        tokio::task::spawn_blocking(move || Table::load(&PathBuf::from(dir), xcompose, &langs))
            .await;
    match built {
        Ok(Ok(table)) => {
            let mut st = state.lock().await;
            st.chars.table = Some(Arc::new(table));
            st.chars.languages = languages;
        }
        Ok(Err(e)) => off(&state, e).await,
        Err(e) => off(&state, e.to_string()).await,
    }
}

async fn off(state: &Shared, why: String) {
    eprintln!("pocod: emoji and characters are off: {why}");
    state.lock().await.chars.problem = format!("Emoji and characters are off: {why}");
}

pub async fn handle(op: &str, req: &Value, state: &Shared, events: &Events) -> Option<Value> {
    let str_arg = |k: &str| req[k].as_str().unwrap_or_default().to_string();
    Some(match op {
        // The Compose keys of each glyph in `g`, [] for one without: Settings' cheat sheet.
        "chars.compose" => {
            let st = state.lock().await;
            let table = st.chars.table.clone();
            let keys: Vec<Value> = req["g"]
                .as_array()
                .into_iter()
                .flatten()
                .map(|g| {
                    let keys = table
                        .as_ref()
                        .and_then(|t| t.compose_keys(g.as_str()?).cloned());
                    json!(keys.unwrap_or_default())
                })
                .collect();
            json!({ "items": keys })
        }
        "chars.search" => {
            let st = state.lock().await;
            let Some(table) = st.chars.table.clone() else {
                let why = match st.chars.problem.as_str() {
                    "" => "The character list is still loading",
                    why => why,
                };
                return Some(json!({ "error": why }));
            };
            let favourites: Vec<String> =
                serde_json::from_value(setting(&st, "favourites").clone()).unwrap_or_default();
            let tone = setting(&st, "skin_tone")
                .as_str()
                .unwrap_or("none")
                .to_string();
            let recent = st.chars.used.recent.clone();
            drop(st);
            table.search(&str_arg("q"), &str_arg("cat"), &recent, &favourites, &tone)
        }
        "chars.insert" | "chars.copy" => {
            let text = str_arg("g");
            if text.is_empty() {
                return Some(json!({ "error": format!("{op} needs g, the text") }));
            }
            let base = req["base"]
                .as_str()
                .map_or_else(|| text.clone(), String::from);
            // A burst of shift+↵ is typed as one text but counts as each [glyph, base] in it.
            let parts: Vec<(String, String)> = match req["parts"].as_array() {
                Some(parts) => parts
                    .iter()
                    .filter_map(|p| Some((p[0].as_str()?.into(), p[1].as_str()?.into())))
                    .collect(),
                None => vec![(text.clone(), base)],
            };
            let mut st = state.lock().await;
            for (glyph, base) in &parts {
                used(&mut st, events, base, glyph, op == "chars.insert");
            }
            drop(st);
            let typed = if op == "chars.insert" {
                wtype(&text).await
            } else {
                Err(String::new())
            };
            // ponytail: no input-method protocol and no paste fallback; without a virtual
            // keyboard the character lands on the clipboard instead.
            match typed {
                Ok(()) => json!({ "ok": true }),
                Err(e) => {
                    if !e.is_empty() {
                        eprintln!("pocod: {e}; copied instead");
                    }
                    match run::copy(&text).await {
                        Ok(()) => json!({ "ok": true, "copied": true }),
                        Err(e) => json!({ "error": e }),
                    }
                }
            }
        }
        _ => return None,
    })
}

/// Remembers `base` for Recent and counts `text` for today; on the third insert of one
/// with a Compose sequence, one tip says how to type it.
fn used(st: &mut State, events: &Events, base: &str, text: &str, inserted: bool) {
    remember(
        &mut st.chars.used.recent,
        base.to_string(),
        RECENT_MAX,
        |a, b| a == b,
    );
    let today = chrono::Local::now().format("%Y-%m-%d").to_string();
    if st.chars.used.day != today {
        st.chars.used.day = today;
        st.chars.used.counts.clear();
    }
    let count = st.chars.used.counts.entry(text.to_string()).or_default();
    *count += u32::from(inserted);
    let tip = inserted
        && *count == TIP_AFTER
        && setting(st, "tips").as_bool() != Some(false)
        && !st.chars.used.tipped.iter().any(|t| t == text);
    let keys = st
        .chars
        .table
        .as_ref()
        .and_then(|t| t.compose_keys(text).cloned());
    if let (true, Some(keys)) = (tip, keys) {
        st.chars.used.tipped.push(text.to_string());
        let n = Notification {
            app: "Tip".into(),
            icon: "keyboard".into(),
            summary: format!("You’ve typed {text} three times today"),
            body: format!("Faster next time: ◆ {}", keys.join(" ")),
            actions: vec![
                ["chars.tip.ok".into(), "Got it".into()],
                ["chars.tip.off".into(), "No more tips".into()],
            ],
            urgency: 0,
            time: now(),
            unread: true,
            ..Default::default()
        };
        post(st, events, n);
    }
    st.chars.save();
}

pub(crate) async fn wtype(text: &str) -> Result<(), String> {
    let out = Command::new("wtype")
        .args(["-s", TYPE_DELAY_MS, "--", text])
        .output()
        .await
        .map_err(|e| format!("wtype: {e}"))?;
    if out.status.success() {
        Ok(())
    } else {
        Err(format!(
            "wtype: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        ))
    }
}

/// What an action on the tip does: "No more tips" turns them off for good.
pub async fn action(key: &str, state: &Shared, events: &Events) {
    if key == "chars.tip.off" {
        crate::set(
            &json!({ "op": "config.set", "key": "characters.tips", "value": false }),
            state,
            events,
        )
        .await;
    }
}
