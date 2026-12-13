//! niri's `config.kdl`, edited in place by the settings that live there (the table and the
//! text edits are `pocod::niri_config`). niri reloads the file by itself.

use crate::Events;
use notify::{RecursiveMode, Watcher};
use pocod::niri_config;
use serde_json::{Value, json};
use std::ffi::CString;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use tokio::process::Command;
use tokio::sync::{Mutex, mpsc};

/// Beside the file, so the `include "poco.kdl"` in it resolves while niri validates it.
const TEMP: &str = ".config.kdl.poco";

static WRITING: Mutex<()> = Mutex::const_new(());

/// `$NIRI_CONFIG`, else niri's own `$XDG_CONFIG_HOME/niri/config.kdl`.
fn path() -> PathBuf {
    if let Some(file) = std::env::var_os("NIRI_CONFIG") {
        return file.into();
    }
    let base = std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|home| PathBuf::from(home).join(".config")))
        .unwrap_or_default();
    base.join("niri/config.kdl")
}

pub fn can_write(dir: &Path) -> bool {
    CString::new(dir.as_os_str().as_bytes())
        .is_ok_and(|dir| unsafe { libc::access(dir.as_ptr(), libc::W_OK) } == 0)
}

/// The file a write goes to, through links: renaming onto a link would replace it. Why it can't
/// be written otherwise. A missing file isn't written either: a new one would replace niri's
/// built-in config, and its binds, with an almost empty one.
fn writable() -> Result<PathBuf, String> {
    let file = std::fs::canonicalize(path()).map_err(|_| "niri has no config.kdl".to_string())?;
    if file.starts_with("/nix/store") {
        return Err("In the Nix store: link config.kdl out of the store to change it here".into());
    }
    match file.parent() {
        Some(dir) if can_write(dir) => Ok(file),
        _ => Err(format!("{} can't be written to", file.display())),
    }
}

pub fn values() -> Value {
    niri_config::read(&std::fs::read_to_string(path()).unwrap_or_default())
}

/// The file Make permanent commits, when it can be written.
pub fn file() -> Option<PathBuf> {
    writable().ok()
}

pub fn event() -> Value {
    let shown = path();
    let home = std::env::var_os("HOME").map(PathBuf::from);
    let shown = home
        .and_then(|home| {
            shown
                .strip_prefix(home)
                .ok()
                .map(|p| Path::new("~").join(p))
        })
        .unwrap_or(shown);
    let problem = writable().err();
    json!({
        "event": "niriconfig",
        "path": shown,
        "exists": path().exists(),
        "writable": problem.is_none(),
        "values": values(),
        "problem": problem.unwrap_or_default(),
    })
}

/// niri's own message: the last "Error:" line, without the frame it draws around it.
pub fn complaint(stderr: &str) -> String {
    stderr
        .lines()
        .rev()
        .find_map(|l| l.trim_start().strip_prefix("Error:"))
        .map(|l| l.trim_start_matches(|c: char| !c.is_alphanumeric()).trim())
        .filter(|l| !l.is_empty())
        .unwrap_or("it didn't say why")
        .to_string()
}

/// Applies `change` to config.kdl: validated by niri on a copy beside it, then renamed over it.
async fn write(change: impl FnOnce(&str) -> Result<String, String>) -> Result<(), String> {
    if crate::safe() {
        return Err("Safe start: settings aren't saved until you log in again".into());
    }
    let _writing = WRITING.lock().await;
    let file = writable()?;
    let text = std::fs::read_to_string(&file).map_err(|e| format!("{}: {e}", file.display()))?;
    let edited = change(&text)?;
    if edited == text {
        return Ok(());
    }
    let temp = file.with_file_name(TEMP);
    let wrote = std::fs::write(&temp, &edited)
        .and_then(|()| std::fs::set_permissions(&temp, std::fs::metadata(&file)?.permissions()));
    if let Err(e) = wrote {
        let _ = std::fs::remove_file(&temp);
        return Err(format!("{}: {e}", temp.display()));
    }
    let checked = Command::new("niri")
        .args(["validate", "-c"])
        .arg(&temp)
        .output()
        .await;
    let verdict = match checked {
        Ok(out) if out.status.success() => Ok(()),
        Ok(out) => Err(format!(
            "niri says: {}",
            complaint(&String::from_utf8_lossy(&out.stderr))
        )),
        Err(e) => Err(format!("niri validate: {e}")),
    };
    match verdict {
        Ok(()) => std::fs::rename(&temp, &file).map_err(|e| format!("{}: {e}", file.display())),
        Err(e) => {
            let _ = std::fs::remove_file(&temp);
            Err(e)
        }
    }
}

/// The `output` nodes of config.kdl, as the file has them now.
pub fn outputs() -> Vec<niri_config::OutputConf> {
    niri_config::outputs(&std::fs::read_to_string(path()).unwrap_or_default())
}

/// Writes `fields` of the output `name` to config.kdl.
pub async fn output(name: &str, fields: &[niri_config::OutputField], events: &Events) -> Value {
    reply(
        write(|text| {
            fields.iter().try_fold(text.to_string(), |text, f| {
                niri_config::set_output(&text, name, f)
            })
        })
        .await,
        events,
    )
}

/// The binds of config.kdl, as the file has them now.
pub fn binds() -> Vec<niri_config::Bind> {
    niri_config::binds(&std::fs::read_to_string(path()).unwrap_or_default())
}

fn reply(done: Result<(), String>, events: &Events) -> Value {
    match done {
        Ok(()) => {
            let _ = events.send(event().to_string());
            let _ = events.send(json!({ "event": "permanent" }).to_string());
            json!({ "ok": true })
        }
        Err(e) => json!({ "error": e }),
    }
}

/// `niri.bind`: the keys of a config.kdl bind, or `new: ""` to delete it. The caller has checked
/// the keys against poco's own.
pub async fn bind(old: &str, new: &str, events: &Events) -> Value {
    reply(
        write(|text| niri_config::rebind(text, old, new)).await,
        events,
    )
}

/// `niri.bind` with `old: ""`: puts back the `lines` of a deleted bind, `gap` lines past the
/// node `after`, as undo sends it.
pub async fn restore(lines: &str, after: &str, gap: usize, events: &Events) -> Value {
    reply(
        write(|text| niri_config::restore_bind(text, lines, after, gap)).await,
        events,
    )
}

/// The `niri.bind` request that puts back the bind on `combo`, before it is deleted.
pub fn restore_request(combo: &str) -> Option<Value> {
    let text = std::fs::read_to_string(path()).ok()?;
    let (lines, after, gap) = niri_config::bind_lines(&text, combo)?;
    Some(
        json!({ "op": "niri.bind", "old": "", "new": combo, "lines": lines, "after": after, "gap": gap }),
    )
}

/// `niri.workspace {action: "add" | "remove" | "move" | "rename" | "output", name, new?, to?, output?}`.
async fn workspace(req: &Value, events: &Events) -> Value {
    let (Some(action), Some(name)) = (req["action"].as_str(), req["name"].as_str()) else {
        return json!({ "error": "niri.workspace needs an action and a name" });
    };
    let new = req["new"].as_str().unwrap_or_default();
    let output = req["output"].as_str().unwrap_or_default();
    reply(
        write(|text| match action {
            "add" => niri_config::add_workspace(text, name),
            "remove" => niri_config::remove_workspace(text, name),
            "move" => {
                let to = req["to"].as_u64().ok_or("move needs a place to go to")?;
                niri_config::move_workspace(text, name, to as usize)
            }
            "output" => niri_config::set_workspace_output(text, name, output),
            "rename" => niri_config::rename_workspace(text, name, new),
            _ => Err(format!("{action}: unknown workspace action")),
        })
        .await,
        events,
    )
}

/// The request that puts back a `niri.workspace`, given the file's values from before it ran; a removed workspace can't come back, since its
/// children would need the whole node.
pub fn workspace_undo(req: &Value, values: &Value) -> Option<Vec<Value>> {
    let name = req["name"].as_str()?;
    let mut back = match req["action"].as_str()? {
        "add" => json!({ "action": "remove", "name": name }),
        "rename" => json!({ "action": "rename", "name": req["new"], "new": name }),
        "move" => {
            let old = values["workspaces"]
                .as_array()?
                .iter()
                .position(|w| w == name)?;
            json!({ "action": "move", "name": name, "to": old })
        }
        "output" => json!({
            "action": "output",
            "name": name,
            "output": values["workspaces.outputs"][name].as_str().unwrap_or_default(),
        }),
        _ => return None,
    };
    back["op"] = "niri.workspace".into();
    Some(vec![back])
}

pub async fn handle(op: &str, req: &Value, events: &Events) -> Option<Value> {
    if op == "niri.workspace" {
        return Some(workspace(req, events).await);
    }
    if op != "niri.set" {
        return None;
    }
    let Some(key) = req["key"].as_str() else {
        return Some(json!({ "error": "niri.set needs a key" }));
    };
    Some(reply(
        write(|text| niri_config::set(text, key, &req["value"])).await,
        events,
    ))
}

/// Sends the event again when the file changes by hand, or its link is moved.
pub async fn watch(events: Events) {
    let (changed, mut on_change) = mpsc::unbounded_channel();
    let link = path();
    let names: Vec<_> = [Some(link.clone()), std::fs::canonicalize(&link).ok()]
        .into_iter()
        .flatten()
        .filter_map(|p| Some((p.parent()?.to_path_buf(), p.file_name()?.to_os_string())))
        .collect();
    let seen = names.clone();
    let Ok(mut watcher) = notify::recommended_watcher(move |res: notify::Result<notify::Event>| {
        let ours = |p: &PathBuf| seen.iter().any(|(_, name)| p.file_name() == Some(name));
        if res.is_ok_and(|ev| !ev.kind.is_access() && ev.paths.iter().any(ours)) {
            let _ = changed.send(());
        }
    }) else {
        return;
    };
    // The folders, not the files: editors replace the file on save.
    for (dir, _) in &names {
        let _ = watcher.watch(dir, RecursiveMode::NonRecursive);
    }
    while on_change.recv().await.is_some() {
        let _ = events.send(event().to_string());
        let _ = events.send(json!({ "event": "permanent" }).to_string());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_removed_workspace_has_no_undo_but_the_other_changes_do() {
        let before =
            json!({ "workspaces": ["a", "b", "c"], "workspaces.outputs": { "a": "DP-1" } });
        let undo = |req: Value| workspace_undo(&req, &before);
        assert!(undo(json!({ "action": "remove", "name": "a" })).is_none());
        let added = undo(json!({ "action": "add", "name": "a" })).unwrap();
        assert_eq!(added[0]["action"], "remove");
        let renamed = undo(json!({ "action": "rename", "name": "a", "new": "b" })).unwrap();
        assert_eq!(
            (&renamed[0]["name"], &renamed[0]["new"]),
            (&json!("b"), &json!("a"))
        );
        let output = undo(json!({ "action": "output", "name": "a", "output": "eDP-1" })).unwrap();
        assert_eq!(output[0]["output"], "DP-1");
        let cleared = undo(json!({ "action": "output", "name": "b", "output": "eDP-1" })).unwrap();
        assert_eq!(cleared[0]["output"], "");
    }

    #[test]
    fn a_move_undoes_to_the_old_index() {
        let before = json!({ "workspaces": ["a", "b", "c"] });
        let moved =
            workspace_undo(&json!({ "action": "move", "name": "c", "to": 0 }), &before).unwrap();
        assert_eq!(moved[0]["to"], 2);
    }

    #[test]
    fn complaint_is_the_last_error_line_without_its_frame() {
        let stderr = "Error:   × error loading config\n  ├─▶ error parsing\n\nError:   × unexpected node `bogus-key`\n   ╭─[b.kdl:2:1]\n 3 │     bogus-key 1\n   ╰────\n";
        assert_eq!(complaint(stderr), "unexpected node `bogus-key`");
        assert_eq!(complaint(""), "it didn't say why");
    }
}
