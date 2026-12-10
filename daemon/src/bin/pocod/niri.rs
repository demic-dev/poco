//! niri's socket: actions, requests, and its event stream, which pocod folds into one
//! `niri` event for the shell (windows, workspaces, the overview) and reads for outputs
//! that go away (board HEdge).

use crate::{Events, Shared};
use serde_json::{Value, json};
use std::{collections::BTreeMap, time::Duration};
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    net::UnixStream,
};

/// How long the event stream waits before reconnecting to a niri that went away.
const RECONNECT: Duration = Duration::from_secs(5);

/// What the shell knows of niri.
#[derive(Default)]
pub struct Niri {
    windows: BTreeMap<u64, Value>,
    workspaces: BTreeMap<u64, Value>,
    overview: bool,
    layout_names: Vec<Value>,
    layout_current: u64,
    /// Output name → "make model", for the card when one goes.
    pub outputs: BTreeMap<String, String>,
}

impl Niri {
    pub fn event(&self) -> Value {
        json!({
            "event": "niri",
            "windows": self.windows.values().collect::<Vec<_>>(),
            "workspaces": self.workspaces.values().collect::<Vec<_>>(),
            "overview": self.overview,
            "layouts": { "names": self.layout_names, "current": self.layout_current },
        })
    }

    /// Folds one event from niri's stream in. False when it changes nothing the shell shows.
    fn apply(&mut self, ev: &Value) -> bool {
        let Some((kind, body)) = ev.as_object().and_then(|o| o.iter().next()) else {
            return false;
        };
        let id = |v: &Value| v["id"].as_u64().unwrap_or_default();
        match kind.as_str() {
            "WorkspacesChanged" => {
                self.workspaces = items(&body["workspaces"]);
            }
            "WorkspaceActivated" => {
                let active = id(body);
                let focused = body["focused"].as_bool().unwrap_or(false);
                let output = self.workspaces.get(&active).map(|w| w["output"].clone());
                for (wid, w) in &mut self.workspaces {
                    if Some(&w["output"]) == output.as_ref() {
                        w["is_active"] = (*wid == active).into();
                    }
                    if focused {
                        w["is_focused"] = (*wid == active).into();
                    }
                }
            }
            "WorkspaceUrgencyChanged" => {
                if let Some(w) = self.workspaces.get_mut(&id(body)) {
                    w["is_urgent"] = body["urgent"].clone();
                }
            }
            "WindowsChanged" => self.windows = items(&body["windows"]),
            "WindowOpenedOrChanged" => {
                let w = body["window"].clone();
                if w["is_focused"] == true {
                    for other in self.windows.values_mut() {
                        other["is_focused"] = false.into();
                    }
                }
                self.windows.insert(id(&w), w);
            }
            "WindowClosed" => {
                self.windows.remove(&id(body));
            }
            "WindowFocusChanged" => {
                let focused = body["id"].as_u64();
                for (wid, w) in &mut self.windows {
                    w["is_focused"] = (Some(*wid) == focused).into();
                }
            }
            "WindowUrgencyChanged" => {
                if let Some(w) = self.windows.get_mut(&id(body)) {
                    w["is_urgent"] = body["urgent"].clone();
                }
            }
            "WindowFocusTimestampChanged" => {
                if let Some(w) = self.windows.get_mut(&id(body)) {
                    w["focus_timestamp"] = body["focus_timestamp"].clone();
                }
            }
            "KeyboardLayoutsChanged" => {
                let layouts = &body["keyboard_layouts"];
                self.layout_names = layouts["names"].as_array().cloned().unwrap_or_default();
                self.layout_current = layouts["current_idx"].as_u64().unwrap_or_default();
            }
            "KeyboardLayoutSwitched" => {
                self.layout_current = body["idx"].as_u64().unwrap_or_default()
            }
            "OverviewOpenedOrClosed" => self.overview = body["is_open"].as_bool().unwrap_or(false),
            _ => return false,
        }
        true
    }

    /// How many workspaces each output holds.
    fn workspaces_per_output(&self) -> BTreeMap<String, usize> {
        let mut counts = BTreeMap::new();
        for w in self.workspaces.values() {
            if let Some(o) = w["output"].as_str() {
                *counts.entry(o.to_string()).or_default() += 1;
            }
        }
        counts
    }
}

fn items(list: &Value) -> BTreeMap<u64, Value> {
    list.as_array()
        .into_iter()
        .flatten()
        .map(|v| (v["id"].as_u64().unwrap_or_default(), v.clone()))
        .collect()
}

/// One action to niri over its socket, e.g. `{"Quit":{"skip_confirmation":true}}`.
pub async fn action(action: Value) -> Result<(), String> {
    let reply = send(&json!({ "Action": action })).await?;
    match reply.get("Err") {
        Some(e) => Err(format!("niri: {}", e.as_str().unwrap_or_default())),
        None => Ok(()),
    }
}

/// A request to niri and its reply, e.g. `"KeyboardLayouts"`.
pub async fn ask(request: &str) -> Result<Value, String> {
    send(&json!(request)).await
}

async fn send(request: &Value) -> Result<Value, String> {
    let sock = std::env::var_os("NIRI_SOCKET").ok_or("niri isn't running")?;
    let stream = UnixStream::connect(sock)
        .await
        .map_err(|e| format!("niri: {e}"))?;
    let (read, mut write) = stream.into_split();
    write
        .write_all(format!("{request}\n").as_bytes())
        .await
        .map_err(|e| format!("niri: {e}"))?;
    let mut line = String::new();
    BufReader::new(read)
        .read_line(&mut line)
        .await
        .map_err(|e| format!("niri: {e}"))?;
    // niri can close the socket without a reply, as it does on Quit.
    if line.is_empty() {
        return Ok(Value::Null);
    }
    serde_json::from_str(&line).map_err(|e| format!("niri: {e}"))
}

/// `niri.action {action}`: what the window menu asks of niri.
pub async fn handle(op: &str, req: &Value) -> Option<Value> {
    match op {
        "niri.action" => Some(match action(req["action"].clone()).await {
            Ok(()) => json!({ "ok": true }),
            Err(e) => json!({ "error": e }),
        }),
        _ => None,
    }
}

/// Follows niri's event stream for as long as pocod runs, reconnecting when niri restarts.
pub async fn watch(state: Shared, events: Events) {
    let Some(sock) = std::env::var_os("NIRI_SOCKET") else {
        return;
    };
    loop {
        if let Err(e) = stream(&sock, &state, &events).await {
            eprintln!("pocod: niri: {e}");
        }
        tokio::time::sleep(RECONNECT).await;
    }
}

async fn stream(sock: &std::ffi::OsStr, state: &Shared, events: &Events) -> Result<(), String> {
    let stream = UnixStream::connect(sock).await.map_err(|e| e.to_string())?;
    let (read, mut write) = stream.into_split();
    write
        .write_all(b"\"EventStream\"\n")
        .await
        .map_err(|e| e.to_string())?;
    let mut lines = BufReader::new(read).lines();
    while let Some(line) = lines.next_line().await.map_err(|e| e.to_string())? {
        let Ok(ev) = serde_json::from_str::<Value>(&line) else {
            continue;
        };
        let mut st = state.lock().await;
        let before = st.niri.workspaces_per_output();
        if !st.niri.apply(&ev) {
            continue;
        }
        let _ = events.send(st.niri.event().to_string());
        let after = st.niri.workspaces_per_output();
        if after.keys().eq(before.keys()) {
            continue;
        }
        for (output, n) in before.iter().filter(|(o, _)| !after.contains_key(*o)) {
            let name = st.niri.outputs.get(output).unwrap_or(output);
            let _ = events.send(unplugged(name, *n).to_string());
        }
        drop(st);
        remember_outputs(state).await;
    }
    Err("the event stream ended".into())
}

/// Names each output by its make and model, ahead of the day it's unplugged.
async fn remember_outputs(state: &Shared) {
    let Ok(reply) = ask("Outputs").await else {
        return;
    };
    let names: BTreeMap<String, String> = reply["Ok"]["Outputs"]
        .as_object()
        .into_iter()
        .flatten()
        .map(|(k, o)| {
            let make = o["make"].as_str().unwrap_or_default();
            let model = o["model"].as_str().unwrap_or_default();
            let name = format!("{make} {model}").trim().to_string();
            (k.clone(), if name.is_empty() { k.clone() } else { name })
        })
        .collect();
    state.lock().await.niri.outputs = names;
}

/// The card a monitor leaves behind: what happened, what niri did, what happens next.
fn unplugged(name: &str, workspaces: usize) -> Value {
    let moved = match workspaces {
        0 => "Its windows moved to the screen that's left.".to_string(),
        1 => "Its workspace moved to the screen that's left.".to_string(),
        n => format!("Its {n} workspaces moved to the screen that's left."),
    };
    json!({
        "event": "ui",
        "surface": "card",
        "icon": "monitor",
        "title": format!("{name} disconnected"),
        "body": format!("{moved} They go back when you plug it in again."),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn focusing_a_window_unfocuses_the_others() {
        let mut n = Niri::default();
        n.apply(&json!({ "WindowsChanged": { "windows": [
            { "id": 1, "is_focused": true }, { "id": 2, "is_focused": false }] } }));
        n.apply(&json!({ "WindowFocusChanged": { "id": 2 } }));
        assert_eq!(n.windows[&1]["is_focused"], false);
        assert_eq!(n.windows[&2]["is_focused"], true);
    }

    #[test]
    fn the_focus_timestamp_follows_its_event() {
        let mut n = Niri::default();
        n.apply(&json!({ "WindowsChanged": { "windows": [{ "id": 1 }] } }));
        assert!(n.apply(&json!({ "WindowFocusTimestampChanged": {
            "id": 1, "focus_timestamp": { "secs": 5, "nanos": 7 } } })));
        assert_eq!(n.windows[&1]["focus_timestamp"]["secs"], 5);
    }

    #[test]
    fn activating_a_workspace_keeps_other_outputs_active() {
        let mut n = Niri::default();
        n.apply(&json!({ "WorkspacesChanged": { "workspaces": [
            { "id": 1, "output": "eDP-1", "is_active": true },
            { "id": 2, "output": "eDP-1", "is_active": false },
            { "id": 3, "output": "DP-1", "is_active": true }] } }));
        n.apply(&json!({ "WorkspaceActivated": { "id": 2, "focused": true } }));
        assert_eq!(n.workspaces[&1]["is_active"], false);
        assert_eq!(n.workspaces[&2]["is_active"], true);
        assert_eq!(n.workspaces[&3]["is_active"], true);
    }

    #[test]
    fn switching_the_layout_moves_the_current_one() {
        let mut n = Niri::default();
        n.apply(&json!({ "KeyboardLayoutsChanged": { "keyboard_layouts": {
            "names": ["English (US)", "Italian"], "current_idx": 0 } } }));
        n.apply(&json!({ "KeyboardLayoutSwitched": { "idx": 1 } }));
        let layouts = &n.event()["layouts"];
        assert_eq!(layouts["names"][1], "Italian");
        assert_eq!(layouts["current"], 1);
    }

    #[test]
    fn layout_changes_send_nothing() {
        let mut n = Niri::default();
        assert!(!n.apply(&json!({ "WindowLayoutsChanged": { "changes": [] } })));
    }

    #[test]
    fn an_unplugged_monitor_says_where_its_workspaces_went() {
        let card = unplugged("DELL U2723", 3);
        assert_eq!(card["title"], "DELL U2723 disconnected");
        assert_eq!(
            card["body"],
            "Its 3 workspaces moved to the screen that's left. They go back when you plug it in again."
        );
    }
}
