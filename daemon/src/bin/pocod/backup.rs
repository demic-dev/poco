//! Export, import and reset of the config folder (Settings › Updates & about › Your config).
//! The archive is a `.tar.gz` of the folder, `override/` included.

use crate::{Events, Shared, now, portal, post};
use pocod::{config, notifications::Notification};
use serde_json::{Value, json};
use std::path::{Path, PathBuf};
use std::process::Command;

/// What a reset leaves of config.toml: its comment lines.
fn reset_text(config: &str) -> String {
    let comments: Vec<&str> = config
        .lines()
        .filter(|l| l.trim_start().starts_with('#'))
        .collect();
    if comments.is_empty() {
        String::new()
    } else {
        comments.join("\n") + "\n"
    }
}

fn tar(args: &[&str], file: &Path, dir: &Path) -> Result<(), String> {
    let out = Command::new("tar")
        .arg(args[0])
        .arg(file)
        .arg("-C")
        .arg(dir)
        .args(&args[1..])
        .output()
        .map_err(|e| format!("tar: {e}"))?;
    if out.status.success() {
        Ok(())
    } else {
        Err(String::from_utf8_lossy(&out.stderr).trim().to_string())
    }
}

fn export(dir: &Path, file: &Path) -> Result<(), String> {
    tar(&["czf", "."], file, dir)
}

/// The folder as it is now, in `state/backup-<unix time>.tar.gz`.
fn backup(dir: &Path, state: &Path) -> Result<(), String> {
    std::fs::create_dir_all(state).map_err(|e| format!("{}: {e}", state.display()))?;
    export(dir, &state.join(format!("backup-{}.tar.gz", now())))
}

/// Unpacks `file` over `dir`, deleting nothing, once its config.toml loads. The folder is
/// backed up first.
fn import(dir: &Path, file: &Path, state: &Path) -> Result<(), String> {
    let temp = state.join(format!("import-{}", now()));
    std::fs::create_dir_all(&temp).map_err(|e| format!("{}: {e}", temp.display()))?;
    let checked = tar(&["xzf"], file, &temp)
        .and_then(|()| {
            std::fs::read_to_string(temp.join("config.toml"))
                .map_err(|_| "The archive has no config.toml".to_string())
        })
        .and_then(|text| config::load(&text).map_err(|p| p.join("; ")));
    let _ = std::fs::remove_dir_all(&temp);
    checked?;
    backup(dir, state)?;
    tar(&["xzf"], file, dir)
}

fn reset(dir: &Path, state: &Path) -> Result<(), String> {
    backup(dir, state)?;
    let path = dir.join("config.toml");
    let text = std::fs::read_to_string(&path).unwrap_or_default();
    std::fs::write(&path, reset_text(&text)).map_err(|e| format!("{}: {e}", path.display()))
}

/// The file a dialog answered with, None when it was cancelled.
fn chosen(answer: &Value) -> Option<PathBuf> {
    answer["uris"]
        .get(0)?
        .as_str()?
        .strip_prefix("file://")
        .map(PathBuf::from)
}

fn downloads() -> Option<String> {
    std::env::var_os("HOME").map(|h| {
        Path::new(&h)
            .join("Downloads")
            .to_string_lossy()
            .into_owned()
    })
}

fn archives() -> Value {
    json!([{ "name": "poco settings", "globs": ["*.tar.gz"] }])
}

async fn blocking(job: impl FnOnce() -> Result<(), String> + Send + 'static) -> Result<(), String> {
    tokio::task::spawn_blocking(job)
        .await
        .map_err(|e| e.to_string())?
}

pub async fn handle(op: &str, state: &Shared, events: &Events) -> Option<Value> {
    if !matches!(op, "config.export" | "config.import" | "config.reset") {
        return None;
    }
    let (dir, kept) = {
        let st = state.lock().await;
        let dir = st
            .config_path
            .parent()
            .map(Path::to_path_buf)
            .unwrap_or_default();
        let kept = st
            .history_path
            .parent()
            .map(Path::to_path_buf)
            .unwrap_or_default();
        (dir, kept)
    };
    let result = match op {
        "config.export" => {
            let name = format!(
                "poco-settings-{}.tar.gz",
                chrono::Local::now().format("%Y-%m-%d")
            );
            let fields = json!({ "app": "poco", "title": "Export settings", "accept": "Export", "filters": archives(), "folder": downloads(), "name": name, "recent": [] });
            let answer = portal::dialog(state, events, "save", fields).await;
            match chosen(&answer) {
                None => Ok(()),
                Some(file) => {
                    let target = file.clone();
                    let done = blocking(move || export(&dir, &target)).await;
                    if done.is_ok() {
                        let body = file
                            .file_name()
                            .unwrap_or_default()
                            .to_string_lossy()
                            .into_owned();
                        post(
                            &mut *state.lock().await,
                            events,
                            Notification {
                                app: "poco".into(),
                                icon: "upload".into(),
                                summary: "Settings exported".into(),
                                body,
                                urgency: 1,
                                time: now(),
                                unread: true,
                                ..Default::default()
                            },
                        );
                    }
                    done
                }
            }
        }
        "config.import" => {
            let fields = json!({ "app": "poco", "title": "Import settings", "accept": "Import", "multiple": false, "directory": false, "filters": archives(), "folder": downloads() });
            let answer = portal::dialog(state, events, "open", fields).await;
            match chosen(&answer) {
                None => Ok(()),
                Some(file) => blocking(move || import(&dir, &file, &kept)).await,
            }
        }
        _ => blocking(move || reset(&dir, &kept)).await,
    };
    Some(match result {
        Ok(()) => json!({ "ok": true }),
        Err(e) => json!({ "error": e }),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scratch(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("poco-backup-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn reset_keeps_comments_only() {
        assert_eq!(
            reset_text("# mine\n[appearance]\nskin = \"glass\"\n  # indented\n"),
            "# mine\n  # indented\n"
        );
        assert_eq!(reset_text("[idle]\nlock = 60\n"), "");
    }

    #[test]
    fn export_then_import_round_trips() {
        let root = scratch("round");
        let (dir, state) = (root.join("config"), root.join("state"));
        std::fs::create_dir_all(dir.join("override")).unwrap();
        std::fs::write(dir.join("config.toml"), "[appearance]\nskin = \"glass\"\n").unwrap();
        std::fs::write(dir.join("override/Clock.qml"), "x").unwrap();
        let archive = root.join("out.tar.gz");
        export(&dir, &archive).unwrap();

        std::fs::write(dir.join("config.toml"), "").unwrap();
        std::fs::write(dir.join("extra.txt"), "kept").unwrap();
        import(&dir, &archive, &state).unwrap();
        assert!(
            std::fs::read_to_string(dir.join("config.toml"))
                .unwrap()
                .contains("glass")
        );
        assert_eq!(
            std::fs::read_to_string(dir.join("extra.txt")).unwrap(),
            "kept"
        );
        assert_eq!(
            std::fs::read_to_string(dir.join("override/Clock.qml")).unwrap(),
            "x"
        );
        let backups = std::fs::read_dir(&state).unwrap().count();
        assert_eq!(backups, 1);
        std::fs::remove_dir_all(&root).unwrap();
    }

    #[test]
    fn an_archive_with_a_bad_config_is_refused_and_changes_nothing() {
        let root = scratch("bad");
        let (dir, state) = (root.join("config"), root.join("state"));
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("config.toml"), "[appearance]\nskin = \"glass\"\n").unwrap();
        let archive = root.join("bad.tar.gz");
        std::fs::write(dir.join("config.toml"), "[appearance]\nskin = \"neon\"\n").unwrap();
        export(&dir, &archive).unwrap();
        std::fs::write(dir.join("config.toml"), "[appearance]\nskin = \"glass\"\n").unwrap();
        let err = import(&dir, &archive, &state).unwrap_err();
        assert!(err.contains("appearance.skin"), "{err}");
        assert!(
            std::fs::read_to_string(dir.join("config.toml"))
                .unwrap()
                .contains("glass")
        );
        std::fs::remove_dir_all(&root).unwrap();
    }
}
