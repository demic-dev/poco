//! Your own QML for any shipped component (board HCustomize): ~/.config/poco/override holds
//! files at the same paths as in the shell. `poco-shell` runs the shell from
//! $XDG_RUNTIME_DIR/poco-shell, a folder of links to the shipped files with yours linked over
//! them; this keeps that folder in step as you add or remove overrides, and Quickshell reloads.

use serde_json::{Value, json};
use std::path::{Path, PathBuf};

fn dir() -> Option<PathBuf> {
    pocod::providers::dir().map(|d| d.with_file_name("override"))
}

/// The folder the shell runs from, when it runs with overrides.
fn farm() -> Option<PathBuf> {
    std::env::var_os("XDG_RUNTIME_DIR").map(|r| PathBuf::from(r).join("poco-shell"))
}

/// Every file under `root`, as paths relative to it.
fn files(root: &Path) -> Vec<PathBuf> {
    let mut out = Vec::new();
    let mut stack = vec![root.to_path_buf()];
    while let Some(d) = stack.pop() {
        for e in std::fs::read_dir(&d).into_iter().flatten().flatten() {
            let p = e.path();
            if p.is_dir() {
                stack.push(p);
            } else if let Ok(rel) = p.strip_prefix(root) {
                out.push(rel.to_path_buf());
            }
        }
    }
    out.sort();
    out
}

/// A path inside the override folder, refusing one that leaves it.
fn inside(rel: &str) -> Result<PathBuf, String> {
    let p = Path::new(rel);
    if rel.is_empty()
        || p.components()
            .any(|c| !matches!(c, std::path::Component::Normal(_)))
    {
        return Err(format!("{rel:?}: expected a path like strip/Header.qml"));
    }
    Ok(dir().ok_or("HOME is not set")?.join(p))
}

/// Links each override into the shell's folder, and a removed one's path back to the shipped file.
pub fn sync() {
    let (Some(over), Some(farm)) = (dir(), farm()) else {
        return;
    };
    let Ok(ship) = std::fs::read_to_string(farm.join(".ship")) else {
        return;
    };
    let ship = PathBuf::from(ship.trim());
    for rel in files(&over) {
        let link = farm.join(&rel);
        if std::fs::read_link(&link).is_ok_and(|t| t == over.join(&rel)) {
            continue;
        }
        if let Some(parent) = link.parent() {
            let _ = std::fs::create_dir_all(parent);
        }
        let _ = std::fs::remove_file(&link);
        if let Err(e) = std::os::unix::fs::symlink(over.join(&rel), &link) {
            eprintln!("pocod: {}: {e}", link.display());
        }
    }
    for rel in files(&farm) {
        let link = farm.join(&rel);
        let Ok(target) = std::fs::read_link(&link) else {
            continue;
        };
        if target.starts_with(&over) && !target.exists() {
            let _ = std::fs::remove_file(&link);
            if ship.join(&rel).exists() {
                let _ = std::os::unix::fs::symlink(ship.join(&rel), &link);
            }
        }
    }
}

pub async fn watch() {
    if std::env::var_os("POCO_SAFE").is_some() {
        return;
    }
    let Some(over) = dir() else { return };
    let _ = std::fs::create_dir_all(&over);
    let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
    let Ok(mut watcher) = notify::recommended_watcher(move |res: notify::Result<notify::Event>| {
        if res.is_ok_and(|ev| !ev.kind.is_access()) {
            let _ = tx.send(());
        }
    }) else {
        return;
    };
    use notify::Watcher;
    if watcher
        .watch(&over, notify::RecursiveMode::Recursive)
        .is_err()
    {
        return;
    }
    sync();
    while rx.recv().await.is_some() {
        tokio::time::sleep(std::time::Duration::from_millis(150)).await;
        while rx.try_recv().is_ok() {}
        sync();
    }
}

pub async fn handle(op: &str, req: &Value) -> Option<Value> {
    let rel = req["path"].as_str().unwrap_or_default();
    Some(match op {
        "override.list" => {
            let items: Vec<String> = dir()
                .map(|d| files(&d))
                .unwrap_or_default()
                .iter()
                .map(|p| p.to_string_lossy().into_owned())
                .collect();
            json!({ "items": items, "running": farm().is_some_and(|f| f.join(".ship").exists()) })
        }
        // Copies the shipped component (`from`, as the shell sees it) to start from, then opens it.
        "override.make" => {
            let made = inside(rel).and_then(|to| {
                if !to.exists() {
                    let from = req["from"].as_str().unwrap_or_default();
                    let text = std::fs::read_to_string(from).map_err(|e| format!("{from}: {e}"))?;
                    if let Some(parent) = to.parent() {
                        std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
                    }
                    std::fs::write(&to, text).map_err(|e| format!("{}: {e}", to.display()))?;
                }
                Ok(to)
            });
            match made {
                Ok(to) => {
                    sync();
                    let argv = vec![
                        "xdg-terminal-exec".into(),
                        "nvim".into(),
                        to.to_string_lossy().into_owned(),
                    ];
                    match crate::run::launch(&argv).await {
                        Ok(()) => json!({ "ok": true, "file": to }),
                        Err(e) => json!({ "error": e }),
                    }
                }
                Err(e) => json!({ "error": e }),
            }
        }
        "override.reset" => {
            match inside(rel).and_then(|p| std::fs::remove_file(p).map_err(|e| e.to_string())) {
                Ok(()) => {
                    sync();
                    json!({ "ok": true })
                }
                Err(e) => json!({ "error": e }),
            }
        }
        _ => return None,
    })
}
