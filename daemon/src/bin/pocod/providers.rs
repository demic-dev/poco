//! Settings › Providers and the palette's providers from files (board HProviders): lists the
//! files, runs their sources and actions, keeps how each answered, and edits the files.

use crate::{Events, Shared, now, post, run};
use notify::{RecursiveMode, Watcher};
use pocod::{config, notifications::Notification, providers as p};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::path::{Path, PathBuf};

/// How a provider has been answering.
#[derive(Default)]
pub struct Stats {
    /// The last answer times, newest last.
    ms: Vec<u64>,
    last: u64,
    errors: Vec<Value>,
    failing: bool,
    /// The last good answer, by query, for `broken = "last"`.
    good: Option<(String, Vec<Value>)>,
}

#[derive(Default)]
pub struct Providers {
    stats: HashMap<String, Stats>,
}

/// Answers slower than this are "slow" (the amber dot).
const SLOW_MS: u64 = 1000;
const KEEP_TIMES: usize = 20;
const KEEP_ERRORS: usize = 3;

fn dir() -> Result<PathBuf, String> {
    p::dir().ok_or_else(|| "HOME is not set".into())
}

/// `file` (as in `web.toml` or `drafts/zotero.toml`) inside the providers folder, refusing
/// anything that would leave it.
fn path(file: &str) -> Result<PathBuf, String> {
    let rel = Path::new(file);
    if file.is_empty()
        || rel.is_absolute()
        || rel
            .components()
            .any(|c| !matches!(c, std::path::Component::Normal(_)))
    {
        return Err(format!("{file:?}: expected a file in the providers folder"));
    }
    Ok(dir()?.join(rel))
}

fn files() -> Vec<String> {
    let Ok(d) = dir() else { return Vec::new() };
    let mut out = Vec::new();
    for (sub, prefix) in [(d.clone(), ""), (d.join("drafts"), "drafts/")] {
        for e in std::fs::read_dir(sub).into_iter().flatten().flatten() {
            let name = e.file_name().to_string_lossy().into_owned();
            if name.ends_with(".toml") {
                out.push(format!("{prefix}{name}"));
            }
        }
    }
    out.sort();
    out
}

fn median(ms: &[u64]) -> u64 {
    let mut v = ms.to_vec();
    v.sort_unstable();
    v.get(v.len() / 2).copied().unwrap_or(0)
}

fn item(file: &str, stats: Option<&Stats>) -> Value {
    let text = path(file)
        .and_then(|f| std::fs::read_to_string(f).map_err(|e| e.to_string()))
        .unwrap_or_default();
    let draft = file.starts_with("drafts/");
    let (doc, problems) = match p::check(&text) {
        Ok(doc) => (doc, Vec::new()),
        Err(problems) => (
            toml_edit::de::from_str::<Value>(&text).unwrap_or(json!({})),
            problems,
        ),
    };
    let src = &doc["source"];
    let (kind, value) = ["run", "url", "file"]
        .into_iter()
        .find_map(|k| src[k].as_str().map(|v| (k, v.to_string())))
        .unwrap_or(("", String::new()));
    let enabled = doc["enabled"].as_bool().unwrap_or(true);
    let ms = stats.map_or(0, |s| median(&s.ms));
    let status = match stats {
        _ if !problems.is_empty() => "bad",
        _ if !enabled => "off",
        Some(s) if s.failing => "bad",
        Some(_) if ms > SLOW_MS => "slow",
        Some(s) if s.last > 0 => "ok",
        _ => "idle",
    };
    json!({
        "file": file, "draft": draft, "text": text, "problems": problems,
        "name": doc["name"].as_str().unwrap_or(file), "prefix": doc["prefix"], "type": doc["type"],
        "icon": doc["icon"], "enabled": enabled, "mixed": doc["mixed"], "words": doc["words"], "max": doc["max"],
        "broken": doc["broken"], "notify": doc["notify"], "permissions": doc["permissions"],
        "source": { "kind": kind, "value": value }, "actions": doc["actions"],
        "status": status, "ms": ms, "last": stats.map_or(0, |s| s.last),
        "errors": stats.map_or(json!([]), |s| json!(s.errors)),
        "modified": path(file).ok().and_then(|f| f.metadata().ok()).and_then(|m| m.modified().ok())
            .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok()).map_or(0, |d| d.as_secs()),
    })
}

pub fn event(st: &crate::State) -> Value {
    let items: Vec<Value> = files()
        .iter()
        .map(|f| item(f, st.providers.stats.get(f)))
        .collect();
    json!({ "event": "providers", "items": items })
}

async fn publish(state: &Shared, events: &Events) {
    let _ = events.send(event(&*state.lock().await).to_string());
}

/// Sends the list again whenever a file in the folder changes.
pub async fn watch(state: Shared, events: Events) {
    let Ok(d) = dir() else { return };
    let _ = std::fs::create_dir_all(d.join("drafts"));
    let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
    let watcher = notify::recommended_watcher(move |res: notify::Result<notify::Event>| {
        if res.is_ok_and(|ev| !ev.kind.is_access()) {
            let _ = tx.send(());
        }
    });
    let Ok(mut watcher) = watcher else { return };
    if let Err(e) = watcher.watch(&d, RecursiveMode::Recursive) {
        eprintln!("pocod: {}: {e}", d.display());
        return;
    }
    while rx.recv().await.is_some() {
        // A save is several events; one list after they settle.
        tokio::time::sleep(std::time::Duration::from_millis(150)).await;
        while rx.try_recv().is_ok() {}
        publish(&state, &events).await;
    }
}

fn load(file: &str) -> Result<(Value, PathBuf), String> {
    let f = path(file)?;
    let text = std::fs::read_to_string(&f).map_err(|e| format!("{file}: {e}"))?;
    let doc = p::check(&text).map_err(|e| format!("{file}: {}", e.join("; ")))?;
    Ok((doc, f.parent().map(Path::to_path_buf).unwrap_or_default()))
}

/// Runs a query and keeps how it went; a failure turns into the provider's `broken` choice.
async fn query(file: &str, q: &str, state: &Shared, events: &Events) -> Value {
    let (doc, folder) = match load(file) {
        Ok(x) => x,
        Err(e) => return json!({ "error": e }),
    };
    let answer = p::query(&doc, &folder, q).await;
    let mut st = state.lock().await;
    let s = st.providers.stats.entry(file.to_string()).or_default();
    let reply = match answer {
        Ok(a) => {
            s.ms.push(a.ms);
            if s.ms.len() > KEEP_TIMES {
                s.ms.remove(0);
            }
            s.last = now();
            s.failing = false;
            s.good = Some((q.to_string(), a.rows.clone()));
            json!({ "rows": a.rows, "ms": a.ms })
        }
        Err(e) => {
            let clock = chrono::Local::now().format("%H:%M:%S").to_string();
            s.errors.push(json!({ "at": clock, "x": e }));
            if s.errors.len() > KEEP_ERRORS {
                s.errors.remove(0);
            }
            let first = !s.failing;
            s.failing = true;
            let rows = match (doc["broken"].as_str(), &s.good) {
                (Some("last"), Some((old, rows))) if old == q => json!(rows),
                (Some("error"), _) => {
                    json!([{ "title": format!("{} stopped answering", doc["name"].as_str().unwrap_or(file)), "note": e, "icon": "alert", "item": {} }])
                }
                _ => json!([]),
            };
            if first && doc["notify"] == true {
                let name = doc["name"].as_str().unwrap_or(file).to_string();
                post(
                    &mut st,
                    events,
                    Notification {
                        app: "poco".into(),
                        icon: "dialog-warning".into(),
                        summary: format!("{name} stopped answering"),
                        body: e.clone(),
                        actions: vec![["providers.logs".into(), "Logs".into()]],
                        urgency: 1,
                        time: now(),
                        unread: true,
                        ..Default::default()
                    },
                );
            }
            json!({ "rows": rows, "failed": e })
        }
    };
    let _ = events.send(event(&st).to_string());
    reply
}

/// Runs a result's action: `enter`, `ctrl+enter` or `ctrl+c`.
async fn act(file: &str, key: &str, item: &Value) -> Value {
    let (doc, folder) = match load(file) {
        Ok(x) => x,
        Err(e) => return json!({ "error": e }),
    };
    // An actions provider's row carries its own command.
    let template = match (doc["type"].as_str(), key) {
        (Some("actions"), "enter") => item["run"].as_str().map(String::from),
        _ => doc["actions"][key].as_str().map(String::from),
    };
    let Some(template) = template else {
        return json!({ "error": format!("{} has no {key} action", doc["name"].as_str().unwrap_or(file)) });
    };
    let done = match p::act(&template, item) {
        Ok(p::Act::Open(x)) => run::launch(&["xdg-open".into(), x]).await,
        Ok(p::Act::Copy(x)) => run::copy(&x).await,
        Ok(p::Act::Run(argv)) => {
            let bin = std::env::temp_dir().join(format!("poco-act-{}", now()));
            let mut full = p::sandbox(&doc, &folder, &bin);
            full.extend(argv);
            match tokio::process::Command::new(&full[0])
                .args(&full[1..])
                .stdin(std::process::Stdio::null())
                .stdout(std::process::Stdio::null())
                .stderr(std::process::Stdio::piped())
                .spawn()
            {
                Ok(child) => {
                    tokio::spawn(async move {
                        if let Ok(out) = child.wait_with_output().await
                            && !out.status.success()
                        {
                            eprintln!(
                                "pocod: provider action: {}",
                                String::from_utf8_lossy(&out.stderr).trim()
                            );
                        }
                        let _ = std::fs::remove_dir_all(&bin);
                    });
                    Ok(())
                }
                Err(e) => Err(format!("bwrap: {e}")),
            }
        }
        Err(e) => Err(e),
    };
    match done {
        Ok(()) => json!({ "ok": true }),
        Err(e) => json!({ "error": e }),
    }
}

fn write(file: &str, text: &str) -> Result<(), String> {
    let f = path(file)?;
    if let Some(parent) = f.parent() {
        std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    std::fs::write(&f, text).map_err(|e| format!("{file}: {e}"))
}

/// A file name for `name` that isn't taken: "Zotero library" → zotero-library.toml.
fn free_name(name: &str) -> Result<String, String> {
    let slug: String = name
        .to_lowercase()
        .chars()
        .map(|c| if c.is_alphanumeric() { c } else { '-' })
        .collect::<String>()
        .split('-')
        .filter(|s| !s.is_empty())
        .collect::<Vec<_>>()
        .join("-");
    let slug = if slug.is_empty() {
        "provider".into()
    } else {
        slug
    };
    let d = dir()?;
    (0..100)
        .map(|n| {
            if n == 0 {
                format!("{slug}.toml")
            } else {
                format!("{slug}-{n}.toml")
            }
        })
        .find(|f| !d.join(f).exists())
        .ok_or_else(|| "no free file name".into())
}

/// The files of a draft: its TOML and its scripts, which share the stem.
fn draft_files(file: &str) -> Result<Vec<PathBuf>, String> {
    let f = path(file)?;
    let stem = f
        .file_stem()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_default();
    let d = f.parent().map(Path::to_path_buf).unwrap_or_default();
    Ok(std::fs::read_dir(&d)
        .into_iter()
        .flatten()
        .flatten()
        .map(|e| e.path())
        .filter(|p| p.file_stem().is_some_and(|s| s.to_string_lossy() == stem))
        .collect())
}

/// The undo for an op that edits a file: put its old text back (or remove a new file).
pub fn before(req: &Value) -> Option<(String, Vec<Value>)> {
    let op = req["op"].as_str()?;
    let file = req["file"].as_str()?;
    let old = path(file)
        .ok()
        .and_then(|f| std::fs::read_to_string(f).ok());
    let back = |f: &str, text: Option<String>| match text {
        Some(text) => json!({ "op": "providers.write", "file": f, "text": text }),
        None => json!({ "op": "providers.remove", "file": f }),
    };
    match op {
        "providers.set" | "providers.write" => {
            Some(("Changed a provider".into(), vec![back(file, old)]))
        }
        "providers.remove" => Some(("Removed a provider".into(), vec![back(file, old)])),
        _ => None,
    }
}

pub async fn handle(op: &str, req: &Value, state: &Shared, events: &Events) -> Option<Value> {
    let file = req["file"].as_str().unwrap_or_default();
    let reply = match op {
        "providers.list" => event(&*state.lock().await),
        "providers.query" => {
            query(
                file,
                req["query"].as_str().unwrap_or_default(),
                state,
                events,
            )
            .await
        }
        "providers.run" => act(file, req["key"].as_str().unwrap_or("enter"), &req["item"]).await,
        "providers.brief" => json!({ "text": p::BRIEF }),
        "providers.set" => {
            let key = req["key"].as_str().unwrap_or_default();
            let edited = path(file)
                .and_then(|f| std::fs::read_to_string(f).map_err(|e| e.to_string()))
                .and_then(|text| config::edit(&text, key, &req["value"]).map_err(|e| e.join("; ")))
                .and_then(|text| p::check(&text).map(|_| text).map_err(|e| e.join("; ")))
                .and_then(|text| write(file, &text));
            match edited {
                Ok(()) => json!({ "ok": true }),
                Err(e) => json!({ "error": e }),
            }
        }
        "providers.write" => match write(file, req["text"].as_str().unwrap_or_default()) {
            Ok(()) => json!({ "ok": true }),
            Err(e) => json!({ "error": e }),
        },
        "providers.remove" => {
            match path(file).and_then(|f| std::fs::remove_file(f).map_err(|e| e.to_string())) {
                Ok(()) => json!({ "ok": true }),
                Err(e) => json!({ "error": e }),
            }
        }
        "providers.duplicate" => {
            let copied = path(file)
                .and_then(|f| std::fs::read_to_string(f).map_err(|e| e.to_string()))
                .and_then(|text| {
                    let name = format!(
                        "{} copy",
                        p::check(&text).map_err(|e| e.join("; "))?["name"]
                            .as_str()
                            .unwrap_or("provider")
                    );
                    let text =
                        config::edit(&text, "name", &json!(name)).map_err(|e| e.join("; "))?;
                    let text =
                        config::edit(&text, "prefix", &json!("")).map_err(|e| e.join("; "))?;
                    let new = free_name(&name)?;
                    write(&new, &text).map(|()| new)
                });
            match copied {
                Ok(new) => json!({ "file": new }),
                Err(e) => json!({ "error": e }),
            }
        }
        "providers.add" => {
            let text = req["text"].as_str().unwrap_or_default();
            let added = p::check(text)
                .map_err(|e| e.join("; "))
                .and_then(|doc| free_name(doc["name"].as_str().unwrap_or("provider")))
                .and_then(|new| write(&new, text).map(|()| new));
            match added {
                Ok(new) => json!({ "file": new }),
                Err(e) => json!({ "error": e }),
            }
        }
        "providers.import" => {
            let src = p::expand(req["path"].as_str().unwrap_or_default());
            let imported = std::fs::read_to_string(&src)
                .map_err(|e| format!("{}: {e}", src.display()))
                .and_then(|text| {
                    let doc = p::check(&text).map_err(|e| e.join("; "))?;
                    let new = free_name(doc["name"].as_str().unwrap_or("provider"))?;
                    write(&new, &text).map(|()| new)
                });
            match imported {
                Ok(new) => json!({ "file": new }),
                Err(e) => json!({ "error": e }),
            }
        }
        // Turn on: the draft's files move into the providers folder.
        "providers.on" | "providers.discard" => {
            let moved = draft_files(file).and_then(|fs| {
                let d = dir()?;
                for f in fs {
                    if op == "providers.on" {
                        let to = d.join(f.file_name().unwrap_or_default());
                        std::fs::rename(&f, to).map_err(|e| e.to_string())?;
                    } else {
                        std::fs::remove_file(&f).map_err(|e| e.to_string())?;
                    }
                }
                Ok(())
            });
            match moved {
                Ok(()) => json!({ "ok": true, "file": file.trim_start_matches("drafts/") }),
                Err(e) => json!({ "error": e }),
            }
        }
        "providers.check" => {
            let src = p::expand(req["path"].as_str().unwrap_or_default());
            match std::fs::read_to_string(&src) {
                Ok(text) => match p::check(&text) {
                    Ok(_) => json!({ "ok": true }),
                    Err(problems) => json!({ "error": problems.join("; "), "problems": problems }),
                },
                Err(e) => json!({ "error": format!("{}: {e}", src.display()) }),
            }
        }
        // A file on disk, or the text of one not saved yet (the Add form's preview).
        "providers.try" => {
            let (text, folder) = match req["text"].as_str() {
                Some(t) => (Ok(t.to_string()), dir().unwrap_or_default()),
                None => {
                    let src = p::expand(req["path"].as_str().unwrap_or_default());
                    let folder = src.parent().map(Path::to_path_buf).unwrap_or_default();
                    (
                        std::fs::read_to_string(&src)
                            .map_err(|e| format!("{}: {e}", src.display())),
                        folder,
                    )
                }
            };
            match text.and_then(|t| p::check(&t).map_err(|e| e.join("; "))) {
                Ok(doc) => {
                    match p::query(&doc, &folder, req["query"].as_str().unwrap_or_default()).await {
                        Ok(a) => json!({ "rows": a.rows, "ms": a.ms }),
                        Err(e) => json!({ "error": e }),
                    }
                }
                Err(e) => json!({ "error": e }),
            }
        }
        _ => return None,
    };
    if op.starts_with("providers.")
        && ![
            "providers.list",
            "providers.query",
            "providers.run",
            "providers.check",
            "providers.try",
            "providers.brief",
        ]
        .contains(&op)
    {
        publish(state, events).await;
    }
    Some(reply)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_file_outside_the_folder_is_refused() {
        assert!(path("../config.toml").is_err());
        assert!(path("/etc/passwd").is_err());
        assert!(path("drafts/zotero.toml").is_ok());
    }

    #[test]
    fn the_median_answer_time_ignores_one_slow_answer() {
        assert_eq!(median(&[30, 40, 2000]), 40);
        assert_eq!(median(&[]), 0);
    }
}
